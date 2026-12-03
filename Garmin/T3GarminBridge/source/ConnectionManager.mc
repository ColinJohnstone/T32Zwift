import Toybox.BluetoothLowEnergy;
import Toybox.Lang;
import Toybox.System;
import Toybox.Timer;
import Toybox.WatchUi;

// Connection states (shared names with ConnectionState.swift where possible).
enum {
    STATE_IDLE,
    STATE_UNSUPPORTED,
    STATE_REGISTERING,
    STATE_SCANNING,
    STATE_CONNECTING,
    STATE_SUBSCRIBING,
    STATE_WAITING_DATA,
    STATE_STREAMING,
    STATE_STALE,
    STATE_RECONNECT_WAIT,
    STATE_FAILED,
    STATE_DEMO
}

enum {
    TIMER_NONE,
    TIMER_REGISTER,
    TIMER_SCAN,
    TIMER_CONNECT,
    TIMER_SUBSCRIBE,
    TIMER_FIRST_DATA,
    TIMER_STALE,
    TIMER_DATA_LOST,
    TIMER_RECONNECT
}

// FTMS profile definition for BluetoothLowEnergy.registerProfile.
module FtmsProfile {
    function serviceUuid() {
        return BluetoothLowEnergy.stringToUuid("00001826-0000-1000-8000-00805f9b34fb");
    }

    function treadmillDataUuid() {
        return BluetoothLowEnergy.stringToUuid("00002acd-0000-1000-8000-00805f9b34fb");
    }

    function definition() as Dictionary {
        return {
            :uuid => serviceUuid(),
            :characteristics => [
                {
                    :uuid => treadmillDataUuid(),
                    :descriptors => [BluetoothLowEnergy.cccdUuid()]
                }
            ]
        };
    }
}

// BLE central lifecycle for the watch. Mirrors the transitions of
// macOS/T3GarminBridge/Services/ConnectionStateMachine.swift (which is unit
// tested): scan -> pair/connect -> enable notifications on 0x2ACD -> stream,
// with timeouts, stale detection and exponential reconnect backoff.
//
// READ-ONLY: the only GATT write is the CCCD descriptor write [0x01, 0x00]
// that enables notifications. Nothing is ever written to the treadmill's
// Fitness Machine Control Point.
class ConnectionManager {
    const SCAN_TIMEOUT_MS = 30000;
    const CONNECT_TIMEOUT_MS = 10000;
    const SUBSCRIBE_TIMEOUT_MS = 5000;
    const FIRST_DATA_TIMEOUT_MS = 10000;
    const STALE_MS = 3000;
    const DATA_LOST_MS = 12000;
    const REGISTER_TIMEOUT_MS = 5000;
    const MAX_BACKOFF_MS = 30000;
    const MAX_SEEN = 8;
    // Manufacturer company ID advertised by the Life Fitness T3 console (observed 2026-11-30).
    const T3_COMPANY_ID = 0x0330;

    var state = STATE_IDLE;
    var detail = "";
    var deviceName = null;
    var reconnectAttempt = 0;
    var seenCount = 0;
    var ftmsSeenCount = 0;
    var lastRssi = null;
    var lastEvent = "";
    var matchReason = "";        // why the connected device was picked
    var seenNames = "";          // first few advertised names, for Diagnostics

    hidden var _metrics;
    hidden var _delegate = null;
    hidden var _device = null;
    hidden var _timer;
    hidden var _timerKind = TIMER_NONE;
    hidden var _profileRegistered = false;
    hidden var _demo = null;
    hidden var _seen as Array<BluetoothLowEnergy.ScanResult> = [];
    hidden var _rejected as Array<BluetoothLowEnergy.ScanResult> = [];   // devices that turned out not to be FTMS treadmills
    hidden var _pendingResult = null;

    function initialize(metrics) {
        _metrics = metrics;
        _timer = new Timer.Timer();
    }

    // ---------------------------------------------------------------- control

    function start() as Void {
        if (!(Toybox has :BluetoothLowEnergy)) {
            state = STATE_UNSUPPORTED;
            detail = "BLE not available on this device";
            return;
        }
        _demo = null;
        reconnectAttempt = 0;
        if (_delegate == null) {
            _delegate = new FtmsBleDelegate(self);
            BluetoothLowEnergy.setDelegate(_delegate);
        }
        if (_profileRegistered) {
            startScan();
            return;
        }
        try {
            BluetoothLowEnergy.registerProfile(FtmsProfile.definition());
            state = STATE_REGISTERING;
            note("registering FTMS profile");
            setTimer(TIMER_REGISTER, REGISTER_TIMEOUT_MS);
        } catch (ex) {
            fail("Profile registration failed");
        }
    }

    function stop() as Void {
        _timer.stop();
        _timerKind = TIMER_NONE;
        if (Toybox has :BluetoothLowEnergy) {
            BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_OFF);
        }
        dropDevice();
        state = STATE_IDLE;
    }

    function restart() as Void {
        stop();
        _metrics.reset();
        start();
    }

    function startDemo() as Void {
        stop();
        _metrics.reset();
        _demo = new DemoSource();
        state = STATE_DEMO;
        detail = "Simulated data";
    }

    function isDemo() as Boolean {
        return state == STATE_DEMO;
    }

    function isLive() as Boolean {
        return state == STATE_STREAMING || state == STATE_DEMO;
    }

    // Called once per second by the app's UI timer.
    function tick(nowMs as Number) as Void {
        if (_demo != null && state == STATE_DEMO) {
            var packet = _demo.next();
            if (packet != null) {
                _metrics.ingest(packet, nowMs);
            }
        }
    }

    // ---------------------------------------------------------- BLE callbacks

    function onProfileRegister(uuid, status) as Void {
        if (state != STATE_REGISTERING) {
            return;
        }
        if (status == BluetoothLowEnergy.STATUS_SUCCESS) {
            _profileRegistered = true;
            note("profile registered");
            startScan();
        } else {
            fail("Profile registration status " + status.toString());
        }
    }

    function onScanResults(scanResults) as Void {
        if (state != STATE_SCANNING) {
            return;
        }
        var next = scanResults.next();
        while (next != null) {
            handleScanResult(next as BluetoothLowEnergy.ScanResult);
            if (state != STATE_SCANNING) {
                return;
            }
            next = scanResults.next();
        }
    }

    function onConnectedStateChanged(device, connectionState) as Void {
        if (connectionState == BluetoothLowEnergy.CONNECTION_STATE_CONNECTED) {
            _device = device;
            if (device.getName() != null) {
                deviceName = device.getName();
            }
            note("connected");
            subscribe();
            return;
        }
        note("disconnected");
        if (state == STATE_IDLE || state == STATE_FAILED || state == STATE_DEMO
                || state == STATE_RECONNECT_WAIT || state == STATE_SCANNING) {
            return;
        }
        scheduleReconnect("Disconnected");
    }

    function onDescriptorWrite(descriptor, status) as Void {
        if (state != STATE_SUBSCRIBING) {
            return;
        }
        if (status == BluetoothLowEnergy.STATUS_SUCCESS) {
            state = STATE_WAITING_DATA;
            note("notifications enabled");
            setTimer(TIMER_FIRST_DATA, FIRST_DATA_TIMEOUT_MS);
        } else {
            dropDevice();
            scheduleReconnect("Subscribe failed (" + status.toString() + ")");
        }
        WatchUi.requestUpdate();
    }

    function onCharacteristicChanged(characteristic, value) as Void {
        if (!characteristic.getUuid().equals(FtmsProfile.treadmillDataUuid())) {
            return;
        }
        if (state == STATE_DEMO || state == STATE_IDLE) {
            return;
        }
        _metrics.ingest(value, System.getTimer());
        if (state != STATE_STREAMING) {
            note("streaming");
        }
        state = STATE_STREAMING;
        detail = "";
        reconnectAttempt = 0;
        setTimer(TIMER_STALE, STALE_MS);
        WatchUi.requestUpdate();
    }

    // -------------------------------------------------------------- internals

    hidden function startScan() as Void {
        state = STATE_SCANNING;
        detail = "";
        _seen = [];
        seenCount = 0;
        ftmsSeenCount = 0;
        seenNames = "";
        BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_SCANNING);
        note("scanning");
        setTimer(TIMER_SCAN, SCAN_TIMEOUT_MS);
        WatchUi.requestUpdate();
    }

    hidden function handleScanResult(result as BluetoothLowEnergy.ScanResult) as Void {
        for (var i = 0; i < _rejected.size(); i++) {
            if (_rejected[i].isSameDevice(result)) {
                return;
            }
        }
        var isNew = true;
        for (var i = 0; i < _seen.size(); i++) {
            if (_seen[i].isSameDevice(result)) {
                isNew = false;
                break;
            }
        }
        var reason = candidateReason(result);
        if (isNew && _seen.size() < MAX_SEEN) {
            _seen.add(result);
            seenCount++;
            if (reason != null) {
                ftmsSeenCount++;
            }
            var name = result.getDeviceName();
            if (name != null && seenNames.length() < 40) {
                seenNames += (seenNames.length() > 0 ? ", " : "") + name;
            }
        }
        if (reason == null) {
            return;
        }
        // First treadmill candidate. FTMS is verified after connecting.
        matchReason = reason;
        _pendingResult = result;
        lastRssi = result.getRssi();
        deviceName = result.getDeviceName();
        BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_OFF);
        state = STATE_CONNECTING;
        note("pairing");
        try {
            _device = BluetoothLowEnergy.pairDevice(result);
        } catch (ex) {
            _device = null;
        }
        if (_device == null) {
            scheduleReconnect("Pairing refused");
            return;
        }
        setTimer(TIMER_CONNECT, CONNECT_TIMEOUT_MS);
        WatchUi.requestUpdate();
    }

    // Why this scan result looks like a treadmill, or null. In order of strength:
    // FTMS UUID in the service list, FTMS service data / UUID in the raw
    // advertisement, then the T3's own signals (name "Treadmill", company 0x0330).
    hidden function candidateReason(result as BluetoothLowEnergy.ScanResult) {
        var target = FtmsProfile.serviceUuid();
        var uuids = result.getServiceUuids();
        if (uuids != null) {
            var u = uuids.next();
            while (u != null) {
                if (target.equals(u)) {
                    return "FTMS UUID";
                }
                u = uuids.next();
            }
        }
        var raw = null;
        if (result has :getRawData) {
            raw = result.getRawData();
        }
        if (raw != null) {
            var machine = AdvertParser.ftmsMachine(raw);
            if (machine == 1) {
                return "FTMS service data";
            }
            if (machine == 2) {
                return "FTMS UUID (raw)";
            }
            if (machine == 0) {
                return null; // FTMS, but another machine type (bike, rower...)
            }
        }
        var name = result.getDeviceName();
        if (name != null && name.toLower().find("treadmill") != null) {
            return "name";
        }
        if (raw != null && AdvertParser.companyId(raw) == T3_COMPANY_ID) {
            return "company 0x0330";
        }
        return null;
    }

    // Connected device is not an FTMS treadmill: remember it, skip it, keep scanning.
    hidden function rejectAndRescan(reason as String) as Void {
        if (_pendingResult != null) {
            _rejected.add(_pendingResult);
            _pendingResult = null;
        }
        dropDevice();
        note("rejected: " + reason);
        startScan();
        detail = reason;
    }

    hidden function subscribe() as Void {
        if (_device == null) {
            return;
        }
        var service = _device.getService(FtmsProfile.serviceUuid());
        if (service == null) {
            rejectAndRescan("No FTMS service on " + (deviceName != null ? deviceName : "device"));
            return;
        }
        var characteristic = service.getCharacteristic(FtmsProfile.treadmillDataUuid());
        if (characteristic == null) {
            rejectAndRescan("No 0x2ACD on " + (deviceName != null ? deviceName : "device"));
            return;
        }
        var cccd = characteristic.getDescriptor(BluetoothLowEnergy.cccdUuid());
        if (cccd == null) {
            dropDevice();
            fail("0x2ACD has no CCCD");
            return;
        }
        state = STATE_SUBSCRIBING;
        note("enabling notifications");
        try {
            cccd.requestWrite([0x01, 0x00]b);
            setTimer(TIMER_SUBSCRIBE, SUBSCRIBE_TIMEOUT_MS);
        } catch (ex) {
            dropDevice();
            scheduleReconnect("CCCD write rejected");
        }
        WatchUi.requestUpdate();
    }

    hidden function scheduleReconnect(reason as String) as Void {
        reconnectAttempt++;
        var delay = 1000;
        for (var i = 1; i < reconnectAttempt && delay < MAX_BACKOFF_MS; i++) {
            delay = delay * 2;
        }
        if (delay > MAX_BACKOFF_MS) {
            delay = MAX_BACKOFF_MS;
        }
        state = STATE_RECONNECT_WAIT;
        detail = reason;
        note("reconnect in " + (delay / 1000).toString() + "s: " + reason);
        setTimer(TIMER_RECONNECT, delay);
        WatchUi.requestUpdate();
    }

    hidden function fail(reason as String) as Void {
        _timer.stop();
        _timerKind = TIMER_NONE;
        state = STATE_FAILED;
        detail = reason;
        note("failed: " + reason);
        WatchUi.requestUpdate();
    }

    hidden function dropDevice() as Void {
        if (_device != null) {
            try {
                BluetoothLowEnergy.unpairDevice(_device);
            } catch (ex) {
                // already gone
            }
            _device = null;
        }
    }

    hidden function setTimer(kind as Number, ms as Number) as Void {
        _timer.stop();
        _timerKind = kind;
        _timer.start(method(:onTimer), ms, false);
    }

    function onTimer() as Void {
        var kind = _timerKind;
        _timerKind = TIMER_NONE;
        switch (kind) {
            case TIMER_REGISTER:
                if (state == STATE_REGISTERING) {
                    // The simulator may never call onProfileRegister; continue anyway.
                    _profileRegistered = true;
                    note("no profile callback; continuing");
                    startScan();
                }
                break;
            case TIMER_SCAN:
                if (state == STATE_SCANNING) {
                    BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_OFF);
                    scheduleReconnect(ftmsSeenCount == 0 ? "No FTMS treadmill found" : "Scan timeout");
                }
                break;
            case TIMER_CONNECT:
                if (state == STATE_CONNECTING) {
                    dropDevice();
                    scheduleReconnect("Connect timeout");
                }
                break;
            case TIMER_SUBSCRIBE:
                if (state == STATE_SUBSCRIBING) {
                    dropDevice();
                    scheduleReconnect("Subscribe timeout");
                }
                break;
            case TIMER_FIRST_DATA:
                if (state == STATE_WAITING_DATA) {
                    dropDevice();
                    scheduleReconnect("No data received");
                }
                break;
            case TIMER_STALE:
                if (state == STATE_STREAMING) {
                    state = STATE_STALE;
                    note("stale");
                    setTimer(TIMER_DATA_LOST, DATA_LOST_MS);
                }
                break;
            case TIMER_DATA_LOST:
                if (state == STATE_STALE) {
                    dropDevice();
                    scheduleReconnect("Data lost");
                }
                break;
            case TIMER_RECONNECT:
                if (state == STATE_RECONNECT_WAIT) {
                    if (_device != null && _device.isConnected()) {
                        subscribe();
                    } else {
                        dropDevice();
                        startScan();
                    }
                }
                break;
        }
        WatchUi.requestUpdate();
    }

    hidden function note(text as String) as Void {
        lastEvent = text;
        System.println("[T3] " + text);
    }

    // ------------------------------------------------------------- display

    function statusText() as String {
        switch (state) {
            case STATE_STREAMING: return deviceName != null ? deviceName : "Connected";
            case STATE_SCANNING: return "Searching...";
            case STATE_CONNECTING: return "Connecting...";
            case STATE_SUBSCRIBING: return "Subscribing...";
            case STATE_WAITING_DATA: return "Waiting for data";
            case STATE_STALE: return "NO DATA";
            case STATE_RECONNECT_WAIT: return "Reconnecting (" + reconnectAttempt.toString() + ")";
            case STATE_REGISTERING: return "Starting BLE...";
            case STATE_FAILED: return "Failed";
            case STATE_UNSUPPORTED: return "BLE unsupported";
            case STATE_DEMO: return "DEMO DATA";
            default: return "Not connected";
        }
    }
}
