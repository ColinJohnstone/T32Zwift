import Combine
import CoreBluetooth
import Foundation
import T3Core

/// CoreBluetooth central for discovery, GATT inspection and live data.
///
/// SAFETY — READ-ONLY. This type never calls `CBPeripheral.writeValue`. The
/// only GATT writes it causes are the CCCD writes CoreBluetooth performs for
/// `setNotifyValue(true, for:)`. The Fitness Machine Control Point (0x2AD9) is
/// never subscribed to (see `ReadOnlyPolicy`). CI fails if `writeValue(` appears
/// anywhere under macOS/.
///
/// Lifecycle decisions (timeouts, reconnect backoff) are made by the
/// platform-independent `ConnectionStateMachine`; this class only performs I/O.
public final class BluetoothManager: NSObject, ObservableObject {

    // MARK: Published state

    @Published public private(set) var bluetoothStatus = "Starting…"
    @Published public private(set) var isBluetoothReady = false
    @Published public private(set) var isDiscoveryScanning = false
    @Published public private(set) var devices: [DiscoveredDeviceRecord] = []
    @Published public private(set) var connectionState: ConnectionState = .idle
    @Published public private(set) var connectedDeviceID: String?
    @Published public private(set) var connectedDeviceName: String?
    @Published public private(set) var services: [GATTServiceInfo] = []
    @Published public private(set) var identifiedProtocol: TreadmillProtocol?
    @Published public private(set) var deviceInformation: [String: String] = [:]
    @Published public private(set) var features: FitnessMachineFeatures?
    @Published public private(set) var speedRange: SupportedRange?
    @Published public private(set) var inclinationRange: SupportedRange?
    @Published public private(set) var lastMachineStatus: String?

    // MARK: Outputs

    /// Raw Treadmill Data (0x2ACD) notifications, on the main queue.
    public var onTreadmillData: (([UInt8], Date) -> Void)?
    /// Diagnostic events: kind, characteristic UUID, raw bytes, message.
    public var onDiagnostic: ((DiagnosticEvent.Kind, String?, [UInt8]?, String?) -> Void)?

    // MARK: Configuration

    /// Applied at the next `connect(to:)`.
    public var configuration: ConnectionStateMachine.Configuration
    /// Subscribe to every notifying characteristic (not just FTMS ones) so
    /// proprietary data shows up in diagnostics. Control Point is always excluded.
    public var subscribeToAllNotifying = true

    // MARK: Private

    private var central: CBCentralManager!
    private var machine: ConnectionStateMachine
    private var known: [UUID: CBPeripheral] = [:]
    private var deviceRecords: [String: DiscoveredDeviceRecord] = [:]
    private var lastDevicePublish = Date.distantPast
    private var machineWantsScan = false
    private var active: CBPeripheral?
    private var lastDeviceID: String?
    private var timer: Timer?
    private var pendingServices = 0
    private var pendingDescriptors = 0
    private var discoveryReported = false
    private var discoveryGeneration = 0

    /// Serial numbers are deliberately not read: captures may be shared publicly.
    private static let doNotRead: Set<String> = [GATTUUID.serialNumber]

    public init(configuration: ConnectionStateMachine.Configuration = ConnectionStateMachine.Configuration()) {
        self.configuration = configuration
        self.machine = ConnectionStateMachine(configuration: configuration)
        super.init()
        central = CBCentralManager(delegate: self, queue: nil) // main queue
    }

    // MARK: Public API

    public func startDiscoveryScan() {
        isDiscoveryScanning = true
        updateScanning()
        log(.scan, message: "discovery scan started")
    }

    public func stopDiscoveryScan() {
        isDiscoveryScanning = false
        updateScanning()
        log(.scan, message: "discovery scan stopped")
    }

    public func clearDiscoveredDevices() {
        deviceRecords.removeAll()
        devices = []
    }

    /// Connect to `deviceID`, or with nil to the first device advertising an FTMS treadmill.
    /// Discovers the full GATT table, reads readable characteristics and subscribes.
    public func connect(to deviceID: String?) {
        if machine.state != .idle { apply(machine.handle(.stop)) }
        machine = ConnectionStateMachine(configuration: configuration)
        if central.state != .poweredOn {
            _ = machine.handle(.bluetoothAvailability(available: false, reason: bluetoothStatus))
        }
        log(.state, message: "connect requested (target: \(deviceID ?? "first FTMS treadmill"))")
        apply(machine.handle(.start(targetID: deviceID)))
    }

    public func disconnect() {
        log(.disconnect, message: "user requested disconnect")
        apply(machine.handle(.stop))
    }

    /// Snapshot of the connected (or last connected) device for export.
    public func connectedDeviceRecord() -> ConnectedDeviceRecord? {
        guard let id = connectedDeviceID ?? lastDeviceID, !services.isEmpty else { return nil }
        return ConnectedDeviceRecord(id: id, name: connectedDeviceName, services: services,
                                     deviceInformation: deviceInformation, features: features,
                                     speedRange: speedRange, inclinationRange: inclinationRange)
    }

    // MARK: Command execution

    private func apply(_ commands: [ConnectionStateMachine.Command]) {
        var followUps: [ConnectionStateMachine.Event] = []
        for command in commands {
            switch command {
            case .startScan:
                machineWantsScan = true
                updateScanning()
                // A treadmill already connected by another app on this Mac (e.g. Zwift)
                // no longer advertises; pick up that shared connection instead.
                DispatchQueue.main.async { [weak self] in self?.adoptTreadmillConnectedByAnotherApp() }
            case .stopScan:
                machineWantsScan = false
                updateScanning()
            case let .connect(id):
                guard let uuid = UUID(uuidString: id),
                      let p = known[uuid] ?? central.retrievePeripherals(withIdentifiers: [uuid]).first else {
                    followUps.append(.connectFailed(reason: "unknown peripheral \(id)"))
                    continue
                }
                known[uuid] = p
                connectedDeviceName = p.name ?? deviceRecords[id]?.name
                log(.connect, message: "connecting to \(p.name ?? id)")
                central.connect(p, options: nil)
            case let .cancelConnection(id):
                if let uuid = UUID(uuidString: id), let p = known[uuid] {
                    central.cancelPeripheralConnection(p)
                }
            case .discoverServices:
                resetGATTState()
                log(.discovery, message: "discovering services")
                active?.discoverServices(nil)
            case .subscribe:
                subscribe()
            case let .setTimer(kind, seconds):
                timer?.invalidate()
                timer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
                    guard let self else { return }
                    if kind != .stale { self.log(.info, message: "timer fired: \(kind.rawValue)") }
                    self.apply(self.machine.handle(.timerFired(kind)))
                }
            case .cancelTimer:
                timer?.invalidate()
                timer = nil
            }
        }
        // Events produced while executing commands run after the batch, so a
        // later command in the batch cannot overwrite their timers.
        for event in followUps { apply(machine.handle(event)) }
        if connectionState != machine.state {
            connectionState = machine.state
            log(.state, message: "state → \(machine.state.label)")
        }
    }

    /// macOS shares one Bluetooth link between apps. If another app (e.g. Zwift on
    /// this Mac) is already connected to an FTMS treadmill, the treadmill stops
    /// advertising, so scanning cannot find it. `retrieveConnectedPeripherals`
    /// can, and connecting to it simply joins the existing link.
    private func adoptTreadmillConnectedByAnotherApp() {
        guard machineWantsScan, central.state == .poweredOn else { return }
        let connected = central.retrieveConnectedPeripherals(withServices: [CBUUID(string: GATTUUID.fitnessMachine)])
        for p in connected {
            let id = p.identifier.uuidString
            known[p.identifier] = p
            if deviceRecords[id] == nil {
                let now = Date()
                deviceRecords[id] = DiscoveredDeviceRecord(
                    id: id, name: p.name, rssi: -127, firstSeen: now, lastSeen: now,
                    advertisement: AdvertisementRecord(localName: p.name, serviceUUIDs: [GATTUUID.fitnessMachine]))
                publishDevices()
            }
            log(.scan, message: "FTMS treadmill already connected by another app: \(p.name ?? id) – sharing that connection")
            apply(machine.handle(.discovered(deviceID: id, advertisesTreadmill: true)))
            if !machineWantsScan { return } // the state machine has moved on to connecting
        }
    }

    private func updateScanning() {
        guard central.state == .poweredOn else { return }
        let want = isDiscoveryScanning || machineWantsScan
        if want, !central.isScanning {
            // nil services: see everything, including devices with proprietary services.
            central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        } else if !want, central.isScanning {
            central.stopScan()
        }
    }

    private func subscribe() {
        guard let p = active else { return }
        for service in p.services ?? [] {
            for c in service.characteristics ?? [] {
                guard c.properties.contains(.notify) || c.properties.contains(.indicate) else { continue }
                let id = GATTUUID.normalize(c.uuid.uuidString)
                guard ReadOnlyPolicy.maySubscribe(to: id) else {
                    log(.info, characteristic: id, message: "not subscribing (read-only policy)")
                    continue
                }
                let essential = [GATTUUID.treadmillData, GATTUUID.fitnessMachineStatus, GATTUUID.trainingStatus].contains(id)
                if essential || subscribeToAllNotifying || machine.state == .inspecting {
                    log(.subscribe, characteristic: id, message: "enabling notifications")
                    p.setNotifyValue(true, for: c)
                }
            }
        }
    }

    private func resetGATTState() {
        services = []
        identifiedProtocol = nil
        deviceInformation = [:]
        features = nil
        speedRange = nil
        inclinationRange = nil
        lastMachineStatus = nil
        pendingServices = 0
        pendingDescriptors = 0
        discoveryReported = false
        discoveryGeneration += 1
    }

    private func finishDiscoveryIfDone(force: Bool = false) {
        guard !discoveryReported, let p = active else { return }
        guard force || (pendingServices == 0 && pendingDescriptors == 0) else { return }
        discoveryReported = true
        rebuildServicesSnapshot(p)
        let identified = ProtocolIdentifier.identify(services)
        identifiedProtocol = identified
        log(.discovery, message: "GATT discovery complete: \(services.count) services; protocol: \(identified.summary)")
        // Largest notification this link can carry = ATT MTU - 3. FTMS records longer than
        // that must be fragmented ("More Data") or get truncated by the server.
        let payload = p.maximumWriteValueLength(for: .withoutResponse)
        log(.info, message: "ATT MTU ≈ \(payload + 3) bytes (max payload \(payload))")
        apply(machine.handle(.servicesDiscovered(hasTreadmillData: identified == .ftmsTreadmill)))
    }

    private func rebuildServicesSnapshot(_ p: CBPeripheral) {
        services = (p.services ?? []).map { s in
            GATTServiceInfo(uuid: s.uuid.uuidString, isPrimary: s.isPrimary, characteristics: (s.characteristics ?? []).map { c in
                GATTCharacteristicInfo(uuid: c.uuid.uuidString,
                                       properties: Self.propertyNames(c.properties),
                                       descriptors: (c.descriptors ?? []).map { $0.uuid.uuidString },
                                       valueHex: c.value.map { Hex.encode([UInt8]($0)) },
                                       isNotifying: c.isNotifying)
            })
        }
    }

    private func log(_ kind: DiagnosticEvent.Kind, characteristic: String? = nil, bytes: [UInt8]? = nil, message: String? = nil) {
        onDiagnostic?(kind, characteristic, bytes, message)
    }

    /// Always-current scan results (the published `devices` list is throttled).
    public func currentDevices() -> [DiscoveredDeviceRecord] {
        deviceRecords.values.sorted {
            ($0.advertisement.advertisesFTMS ? 0 : 1, -$0.rssi, $0.id) < ($1.advertisement.advertisesFTMS ? 0 : 1, -$1.rssi, $1.id)
        }
    }

    private func publishDevices() {
        devices = currentDevices()
        lastDevicePublish = Date()
    }

    static func propertyNames(_ p: CBCharacteristicProperties) -> [String] {
        let table: [(CBCharacteristicProperties, String)] = [
            (.broadcast, "broadcast"), (.read, "read"), (.writeWithoutResponse, "writeWithoutResponse"),
            (.write, "write"), (.notify, "notify"), (.indicate, "indicate"),
            (.authenticatedSignedWrites, "authenticatedSignedWrites"), (.extendedProperties, "extendedProperties"),
            (.notifyEncryptionRequired, "notifyEncryptionRequired"), (.indicateEncryptionRequired, "indicateEncryptionRequired"),
        ]
        return table.filter { p.contains($0.0) }.map(\.1)
    }

    static func describe(_ state: CBManagerState) -> (ready: Bool, text: String) {
        switch state {
        case .poweredOn: return (true, "On")
        case .poweredOff: return (false, "Bluetooth is off")
        case .unauthorized: return (false, "Permission denied – System Settings › Privacy & Security › Bluetooth")
        case .unsupported: return (false, "Bluetooth LE unsupported on this Mac")
        case .resetting: return (false, "Resetting")
        case .unknown: return (false, "Starting…")
        @unknown default: return (false, "Unknown state")
        }
    }

    static func merge(_ old: AdvertisementRecord, _ new: AdvertisementRecord) -> AdvertisementRecord {
        var uuids = old.serviceUUIDs
        for u in new.serviceUUIDs where !uuids.contains(u) { uuids.append(u) }
        return AdvertisementRecord(localName: new.localName ?? old.localName,
                                   serviceUUIDs: uuids,
                                   serviceDataHex: old.serviceDataHex.merging(new.serviceDataHex) { $1 },
                                   manufacturerDataHex: new.manufacturerDataHex ?? old.manufacturerDataHex,
                                   txPowerLevel: new.txPowerLevel ?? old.txPowerLevel,
                                   isConnectable: new.isConnectable ?? old.isConnectable)
    }
}

// MARK: - CBCentralManagerDelegate

extension BluetoothManager: CBCentralManagerDelegate {

    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let (ready, text) = Self.describe(central.state)
        isBluetoothReady = ready
        bluetoothStatus = text
        log(.state, message: "Bluetooth: \(text)")
        apply(machine.handle(.bluetoothAvailability(available: ready, reason: text)))
        updateScanning()
    }

    public func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                               advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let id = peripheral.identifier.uuidString
        known[peripheral.identifier] = peripheral
        let now = Date()

        let serviceData = (advertisementData[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data]) ?? [:]
        let adv = AdvertisementRecord(
            localName: advertisementData[CBAdvertisementDataLocalNameKey] as? String,
            serviceUUIDs: ((advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID]) ?? []).map { $0.uuidString },
            serviceDataHex: Dictionary(uniqueKeysWithValues: serviceData.map { ($0.key.uuidString, Hex.encode([UInt8]($0.value))) }),
            manufacturerDataHex: (advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data).map { Hex.encode([UInt8]($0)) },
            txPowerLevel: (advertisementData[CBAdvertisementDataTxPowerLevelKey] as? NSNumber)?.intValue,
            isConnectable: (advertisementData[CBAdvertisementDataIsConnectable] as? NSNumber)?.boolValue)
        let rssi = RSSI.intValue == 127 ? -127 : RSSI.intValue // 127 = RSSI unavailable

        let previous = deviceRecords[id]
        var record = previous ?? DiscoveredDeviceRecord(id: id, name: nil, rssi: rssi, firstSeen: now, lastSeen: now,
                                                        advertisement: AdvertisementRecord())
        record.name = peripheral.name ?? adv.localName ?? record.name
        record.rssi = rssi
        record.lastSeen = now
        record.advertisement = Self.merge(record.advertisement, adv)
        deviceRecords[id] = record

        if previous == nil {
            log(.scan, message: "discovered \(record.name ?? "(no name)") \(id) rssi \(rssi) services [\(record.advertisement.serviceUUIDs.joined(separator: ","))]")
        }
        if previous?.advertisement.advertisesFTMS != true, record.advertisement.advertisesFTMS {
            let sd = record.advertisement.serviceDataHex[GATTUUID.fitnessMachine] ?? "none"
            log(.scan, message: "FTMS advertiser: \(record.name ?? id) service data \(sd) → \(record.advertisement.ftms?.machineTypes.joined(separator: "/") ?? "no machine type")")
        }
        // Publish immediately when anything about the device changed (a second
        // advertising packet often carries the FTMS service data), otherwise at most 2 Hz.
        let changed = previous == nil || previous?.advertisement != record.advertisement || previous?.name != record.name
        if changed || now.timeIntervalSince(lastDevicePublish) > 0.5 { publishDevices() }

        if machineWantsScan {
            apply(machine.handle(.discovered(deviceID: id, advertisesTreadmill: record.advertisement.looksLikeTreadmill)))
        }
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        active = peripheral
        peripheral.delegate = self
        connectedDeviceID = peripheral.identifier.uuidString
        lastDeviceID = connectedDeviceID
        connectedDeviceName = peripheral.name ?? connectedDeviceName
        log(.connect, message: "connected to \(peripheral.name ?? peripheral.identifier.uuidString)")
        apply(machine.handle(.connected))
    }

    public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        let reason = error?.localizedDescription ?? "unknown error"
        log(.error, message: "failed to connect: \(reason)")
        apply(machine.handle(.connectFailed(reason: reason)))
    }

    public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        log(.disconnect, message: "disconnected from \(peripheral.name ?? peripheral.identifier.uuidString)"
            + (error.map { ": \($0.localizedDescription)" } ?? ""))
        if active === peripheral { active = nil }
        connectedDeviceID = nil
        apply(machine.handle(.disconnected(reason: error?.localizedDescription)))
    }
}

// MARK: - CBPeripheralDelegate

extension BluetoothManager: CBPeripheralDelegate {

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if let error {
            log(.error, message: "service discovery failed: \(error.localizedDescription)")
            return // the state machine's discovery timeout handles recovery
        }
        let list = peripheral.services ?? []
        log(.discovery, message: "services: \(list.map { $0.uuid.uuidString }.joined(separator: ", "))")
        pendingServices = list.count
        if list.isEmpty { finishDiscoveryIfDone() }
        for s in list { peripheral.discoverCharacteristics(nil, for: s) }
    }

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        pendingServices -= 1
        if let error {
            log(.error, characteristic: service.uuid.uuidString, message: "characteristic discovery failed: \(error.localizedDescription)")
        }
        for c in service.characteristics ?? [] {
            let id = GATTUUID.normalize(c.uuid.uuidString)
            log(.discovery, characteristic: id, message: "characteristic in \(service.uuid.uuidString): [\(Self.propertyNames(c.properties).joined(separator: ","))]")
            pendingDescriptors += 1
            peripheral.discoverDescriptors(for: c)
            if c.properties.contains(.read), !Self.doNotRead.contains(id) {
                peripheral.readValue(for: c)
            }
        }
        if pendingServices == 0 {
            // Fallback: some stacks never answer descriptor discovery for every characteristic.
            let generation = discoveryGeneration
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                guard let self, self.discoveryGeneration == generation, !self.discoveryReported else { return }
                self.log(.info, message: "descriptor discovery incomplete after 3 s; continuing")
                self.finishDiscoveryIfDone(force: true)
            }
        }
        finishDiscoveryIfDone()
    }

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverDescriptorsFor characteristic: CBCharacteristic, error: Error?) {
        pendingDescriptors = max(0, pendingDescriptors - 1)
        if let error {
            log(.error, characteristic: characteristic.uuid.uuidString, message: "descriptor discovery failed: \(error.localizedDescription)")
        }
        finishDiscoveryIfDone()
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        let id = GATTUUID.normalize(characteristic.uuid.uuidString)
        if let error {
            log(.error, characteristic: id, message: "subscribe failed: \(error.localizedDescription)")
        } else {
            log(.subscribe, characteristic: id, message: characteristic.isNotifying ? "notifications enabled" : "notifications disabled")
        }
        rebuildServicesSnapshot(peripheral)
        if id == GATTUUID.treadmillData {
            if let error {
                apply(machine.handle(.subscribeFailed(reason: error.localizedDescription)))
            } else if characteristic.isNotifying {
                apply(machine.handle(.subscribed))
            }
        }
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        let id = GATTUUID.normalize(characteristic.uuid.uuidString)
        if let error {
            log(.error, characteristic: id, message: "value update failed: \(error.localizedDescription)")
            return
        }
        let now = Date()
        let bytes = [UInt8](characteristic.value ?? Data())
        let kind: DiagnosticEvent.Kind = characteristic.isNotifying ? .notification : .read
        log(kind, characteristic: id, bytes: bytes)

        switch id {
        case GATTUUID.treadmillData:
            onTreadmillData?(bytes, now)
            apply(machine.handle(.dataReceived))
        case GATTUUID.fitnessMachineFeature:
            features = try? FitnessMachineFeatures.parse(bytes)
        case GATTUUID.supportedSpeedRange:
            speedRange = try? SupportedRange.parseSpeed(bytes)
        case GATTUUID.supportedInclinationRange:
            inclinationRange = try? SupportedRange.parseInclination(bytes)
        case GATTUUID.fitnessMachineStatus:
            lastMachineStatus = (try? FitnessMachineStatus.parse(bytes))?.summary
        case GATTUUID.manufacturerName, GATTUUID.modelNumber, GATTUUID.hardwareRevision,
             GATTUUID.firmwareRevision, GATTUUID.softwareRevision:
            deviceInformation[GATTUUID.name(for: id) ?? id] = String(decoding: bytes, as: UTF8.self)
        default:
            break
        }
        if kind == .read { rebuildServicesSnapshot(peripheral) }
    }
}
