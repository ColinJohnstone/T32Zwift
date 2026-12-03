import Toybox.BluetoothLowEnergy;
import Toybox.Lang;
import Toybox.System;

// Connects to the Mac relay ("T3 Footpod") and subscribes to its private
// incline channel (see macOS/T3GarminBridge/FTMS/InclineBroadcast.swift).
//
// Data fields cannot use Toybox.Timer, so all timeouts are checked in tick(),
// which the field calls from compute() about once per second.
//
// Read-only towards the Mac: the only write is the CCCD "enable notifications" value.
module InclineProtocol {
    function serviceUuid() {
        return BluetoothLowEnergy.stringToUuid("85110001-3999-46ce-b6d2-42300f978f06");
    }

    function characteristicUuid() {
        return BluetoothLowEnergy.stringToUuid("85110002-3999-46ce-b6d2-42300f978f06");
    }

    // Mirrors InclineBroadcast.decode: [flags][incline sint16 0.1 %][speed uint16 0.01 km/h].
    // Returns the incline in % or null when absent / malformed.
    function parseIncline(b as ByteArray) {
        if (b.size() < 3 || (b[0] & 0x01) == 0) {
            return null;
        }
        var v = b[1] | (b[2] << 8);
        if (v >= 0x8000) {
            v -= 0x10000;
        }
        return v / 10.0;
    }
}

enum {
    LINK_OFF,
    LINK_UNSUPPORTED,
    LINK_REGISTERING,
    LINK_SCANNING,
    LINK_CONNECTING,
    LINK_SUBSCRIBING,
    LINK_STREAMING,
    LINK_WAIT
}

class InclineLink extends BluetoothLowEnergy.BleDelegate {
    const RELAY_NAME = "T3 Footpod";
    const REGISTER_MS = 5000;
    const SCAN_MS = 20000;
    const CONNECT_MS = 10000;
    const SUBSCRIBE_MS = 5000;
    const STALE_MS = 3000;
    const DATA_LOST_MS = 15000;
    const RETRY_MS = 5000;

    var state = LINK_OFF;
    var lastIncline = null;
    var lastDataMs = null;

    hidden var _device = null;
    hidden var _deadline = 0;
    hidden var _rejected as Array<BluetoothLowEnergy.ScanResult> = [];
    hidden var _pending = null;

    function initialize() {
        BleDelegate.initialize();
    }

    function start() as Void {
        if (!(Toybox has :BluetoothLowEnergy)) {
            state = LINK_UNSUPPORTED;
            return;
        }
        BluetoothLowEnergy.setDelegate(self);
        try {
            BluetoothLowEnergy.registerProfile({
                :uuid => InclineProtocol.serviceUuid(),
                :characteristics => [{
                    :uuid => InclineProtocol.characteristicUuid(),
                    :descriptors => [BluetoothLowEnergy.cccdUuid()]
                }]
            });
            state = LINK_REGISTERING;
            _deadline = System.getTimer() + REGISTER_MS;
        } catch (ex) {
            state = LINK_UNSUPPORTED;
        }
    }

    function stop() as Void {
        if (Toybox has :BluetoothLowEnergy) {
            BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_OFF);
        }
        drop();
        state = LINK_OFF;
    }

    // Incline in %, only if a packet arrived within STALE_MS.
    function freshIncline(now as Number) {
        if (state != LINK_STREAMING || lastDataMs == null || now - lastDataMs > STALE_MS) {
            return null;
        }
        return lastIncline;
    }

    function shortStatus() as String {
        switch (state) {
            case LINK_SCANNING: return "Search";
            case LINK_CONNECTING: return "Link";
            case LINK_SUBSCRIBING: return "Link";
            case LINK_STREAMING: return "No data";
            case LINK_WAIT: return "Retry";
            case LINK_REGISTERING: return "BLE";
            case LINK_UNSUPPORTED: return "No BLE";
            default: return "--";
        }
    }

    // Timeouts and retries; called about once per second.
    function tick(now as Number) as Void {
        if (state == LINK_STREAMING) {
            if (lastDataMs != null && now - lastDataMs > DATA_LOST_MS) {
                drop();
                retryLater(now);
            }
            return;
        }
        if (_deadline == 0 || now < _deadline) {
            return;
        }
        if (state == LINK_REGISTERING || state == LINK_WAIT) {
            startScan(now); // the simulator may never call onProfileRegister
        } else if (state == LINK_SCANNING) {
            BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_OFF);
            retryLater(now);
        } else if (state == LINK_CONNECTING || state == LINK_SUBSCRIBING) {
            drop();
            retryLater(now);
        }
    }

    hidden function startScan(now as Number) as Void {
        state = LINK_SCANNING;
        _deadline = now + SCAN_MS;
        BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_SCANNING);
    }

    hidden function retryLater(now as Number) as Void {
        state = LINK_WAIT;
        _deadline = now + RETRY_MS;
    }

    hidden function drop() as Void {
        if (_device != null) {
            try {
                BluetoothLowEnergy.unpairDevice(_device);
            } catch (ex) {
            }
            _device = null;
        }
    }

    // ---- BleDelegate callbacks

    function onProfileRegister(uuid, status) {
        if (state == LINK_REGISTERING && status == BluetoothLowEnergy.STATUS_SUCCESS) {
            startScan(System.getTimer());
        }
    }

    function onScanResults(scanResults) {
        if (state != LINK_SCANNING) {
            return;
        }
        var next = scanResults.next();
        while (next != null) {
            var result = next as BluetoothLowEnergy.ScanResult;
            if (isRelay(result)) {
                BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_OFF);
                _pending = result;
                state = LINK_CONNECTING;
                _deadline = System.getTimer() + CONNECT_MS;
                try {
                    _device = BluetoothLowEnergy.pairDevice(result);
                } catch (ex) {
                    _device = null;
                }
                if (_device == null) {
                    retryLater(System.getTimer());
                }
                return;
            }
            next = scanResults.next();
        }
    }

    hidden function isRelay(result as BluetoothLowEnergy.ScanResult) as Boolean {
        for (var i = 0; i < _rejected.size(); i++) {
            if (_rejected[i].isSameDevice(result)) {
                return false;
            }
        }
        var name = result.getDeviceName();
        if (name != null && name.equals(RELAY_NAME)) {
            return true;
        }
        var uuids = result.getServiceUuids();
        if (uuids != null) {
            var target = InclineProtocol.serviceUuid();
            var u = uuids.next();
            while (u != null) {
                if (target.equals(u)) {
                    return true;
                }
                u = uuids.next();
            }
        }
        return false;
    }

    function onConnectedStateChanged(device, connectionState) {
        if (connectionState != BluetoothLowEnergy.CONNECTION_STATE_CONNECTED) {
            if (state != LINK_OFF && state != LINK_WAIT && state != LINK_SCANNING) {
                _device = null;
                retryLater(System.getTimer());
            }
            return;
        }
        _device = device;
        var service = device.getService(InclineProtocol.serviceUuid());
        var ch = service != null ? service.getCharacteristic(InclineProtocol.characteristicUuid()) : null;
        var cccd = ch != null ? ch.getDescriptor(BluetoothLowEnergy.cccdUuid()) : null;
        if (cccd == null) {
            // Not the relay (or an old Mac app without the incline channel): skip it.
            if (_pending != null) {
                _rejected.add(_pending);
            }
            drop();
            retryLater(System.getTimer());
            return;
        }
        state = LINK_SUBSCRIBING;
        _deadline = System.getTimer() + SUBSCRIBE_MS;
        try {
            cccd.requestWrite([0x01, 0x00]b);
        } catch (ex) {
            drop();
            retryLater(System.getTimer());
        }
    }

    function onDescriptorWrite(descriptor, status) {
        if (state != LINK_SUBSCRIBING) {
            return;
        }
        if (status == BluetoothLowEnergy.STATUS_SUCCESS) {
            state = LINK_STREAMING;
            lastDataMs = System.getTimer();
        } else {
            drop();
            retryLater(System.getTimer());
        }
    }

    function onCharacteristicChanged(characteristic, value) {
        if (!characteristic.getUuid().equals(InclineProtocol.characteristicUuid())) {
            return;
        }
        lastDataMs = System.getTimer();
        lastIncline = InclineProtocol.parseIncline(value);
    }
}
