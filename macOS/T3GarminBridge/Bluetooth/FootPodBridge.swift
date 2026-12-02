import Combine
import CoreBluetooth
import Foundation
import T3Core

/// Turns the Mac into a Bluetooth relay for the treadmill, advertised as
/// "T3 Footpod":
///
///  * **Foot pod** (Running Speed and Cadence, 0x1814) for Garmin watches:
///    speed and distance, so the native Treadmill / Indoor Run activity
///    shows and records them. Cadence is sent as 0 (the treadmill does not
///    measure it); RSC has no incline field.
///  * **FTMS treadmill relay** (0x1826, optional) for Zwift and other apps
///    running on ANOTHER device: the treadmill's own Treadmill Data (speed,
///    distance, incline, time …) is forwarded unchanged, fragmented if the
///    receiving device's link is small. No Control Point is exposed, so
///    nothing can control the treadmill through the relay.
///
/// Data is only sent when a real treadmill update arrives; if the treadmill
/// goes quiet, so does the relay. While running, the Mac is kept from
/// idle-sleeping (the lid must stay open).
public final class FootPodBridge: NSObject, ObservableObject {
    @Published public private(set) var isRunning = false
    @Published public private(set) var relaysFTMS = false
    @Published public private(set) var status = "Off"
    /// Watches subscribed to the foot pod.
    @Published public private(set) var subscriberCount = 0
    /// Apps (e.g. Zwift) subscribed to the FTMS relay.
    @Published public private(set) var ftmsSubscriberCount = 0
    /// Garmin "T3 Incline" data fields subscribed to the incline channel.
    @Published public private(set) var inclineSubscriberCount = 0
    @Published public private(set) var lastSentSpeedKmh: Double?
    @Published public private(set) var packetsSent = 0

    public let localName = "T3 Footpod"

    /// Optional diagnostics hook.
    public var onDiagnostic: ((String) -> Void)?

    private var manager: CBPeripheralManager?
    private var rscMeasurement: CBMutableCharacteristic?
    private var ftmsData: CBMutableCharacteristic?
    private var inclineData: CBMutableCharacteristic?
    private var ftmsCentrals: [CBCentral] = []
    private var featureBytes: [UInt8] = []
    private var pendingServices = 0
    private var sleepActivity: NSObjectProtocol?

    public override init() { super.init() }

    /// - Parameters:
    ///   - relayToZwift: also advertise an FTMS treadmill that forwards the T3's data.
    ///   - machineFeatures: the treadmill's Fitness Machine Feature bits (from 0x2ACC), if known.
    public func start(relayToZwift: Bool, machineFeatures: UInt32?) {
        guard manager == nil else { return }
        isRunning = true
        relaysFTMS = relayToZwift
        // Default: total distance, inclination, elapsed time. Target settings always 0: no control.
        let features = machineFeatures ?? 0x0000_100C
        featureBytes = [UInt8(features & 0xFF), UInt8((features >> 8) & 0xFF),
                        UInt8((features >> 16) & 0xFF), UInt8(features >> 24), 0, 0, 0, 0]
        status = "Waiting for Bluetooth…"
        sleepActivity = ProcessInfo.processInfo.beginActivity(
            options: [.idleSystemSleepDisabled, .userInitiated],
            reason: "Relaying treadmill data to the watch / Zwift")
        manager = CBPeripheralManager(delegate: self, queue: nil)
        onDiagnostic?("relay started (foot pod\(relayToZwift ? " + FTMS for Zwift" : ""))")
    }

    public func stop() {
        manager?.stopAdvertising()
        manager?.removeAllServices()
        manager = nil
        rscMeasurement = nil
        ftmsData = nil
        inclineData = nil
        inclineSubscriberCount = 0
        ftmsCentrals.removeAll()
        if let activity = sleepActivity {
            ProcessInfo.processInfo.endActivity(activity)
            sleepActivity = nil
        }
        isRunning = false
        relaysFTMS = false
        subscriberCount = 0
        ftmsSubscriberCount = 0
        lastSentSpeedKmh = nil
        status = "Off"
        onDiagnostic?("relay stopped")
    }

    /// Foot pod: call once per real treadmill update.
    public func publish(speedKmh: Double, totalDistanceMeters: Double?) {
        guard let manager, let rscMeasurement, subscriberCount > 0 else { return }
        let bytes = RunningSpeedCadence.encodeMeasurement(speedKmh: speedKmh, totalDistanceMeters: totalDistanceMeters)
        // If the transmit queue is full the update is dropped; the next one follows in ~1 s.
        if manager.updateValue(Data(bytes), for: rscMeasurement, onSubscribedCentrals: nil) {
            packetsSent += 1
            lastSentSpeedKmh = speedKmh
            updateStatus()
        }
    }

    /// Incline channel for the Garmin data field: call once per real treadmill update.
    public func publishIncline(_ inclinePercent: Double?, speedKmh: Double?) {
        guard let manager, let inclineData, inclineSubscriberCount > 0 else { return }
        _ = manager.updateValue(Data(InclineBroadcast.encode(inclinePercent: inclinePercent, speedKmh: speedKmh)),
                                for: inclineData, onSubscribedCentrals: nil)
    }

    /// FTMS relay: forward one decoded Treadmill Data record to subscribed apps,
    /// fragmented to each app's link size.
    public func relay(_ packet: TreadmillDataPacket) {
        guard let manager, let ftmsData, !ftmsCentrals.isEmpty else { return }
        for central in ftmsCentrals {
            let maxLength = max(central.maximumUpdateValueLength, 20)
            for fragment in TreadmillDataEncoder.encodeFragmented(packet, maxLength: maxLength) {
                _ = manager.updateValue(Data(fragment), for: ftmsData, onSubscribedCentrals: [central])
            }
        }
    }

    private func updateStatus() {
        var parts: [String] = []
        if subscriberCount > 0 {
            parts.append(lastSentSpeedKmh.map { String(format: "Watch: sending %.1f km/h", $0) } ?? "Watch connected")
        } else {
            parts.append("Watch: not connected")
        }
        if relaysFTMS {
            parts.append(ftmsSubscriberCount > 0 ? "Zwift: connected" : "Zwift: not connected")
        }
        if inclineSubscriberCount > 0 { parts.append("Incline field: connected") }
        status = parts.joined(separator: " · ")
    }
}

extension FootPodBridge: CBPeripheralManagerDelegate {

    public func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        guard peripheral.state == .poweredOn else {
            status = "Bluetooth not available (\(peripheral.state.rawValue))"
            return
        }
        // Foot pod (RSC)
        let measurement = CBMutableCharacteristic(
            type: CBUUID(string: RunningSpeedCadence.measurementUUID), properties: [.notify],
            value: nil, permissions: [.readable])
        let feature = CBMutableCharacteristic(
            type: CBUUID(string: RunningSpeedCadence.featureUUID), properties: [.read],
            value: Data(RunningSpeedCadence.featureValue), permissions: [.readable])
        let location = CBMutableCharacteristic(
            type: CBUUID(string: RunningSpeedCadence.sensorLocationUUID), properties: [.read],
            value: Data(RunningSpeedCadence.sensorLocationValue), permissions: [.readable])
        let rsc = CBMutableService(type: CBUUID(string: RunningSpeedCadence.serviceUUID), primary: true)
        rsc.characteristics = [measurement, feature, location]
        rscMeasurement = measurement
        pendingServices = 1
        peripheral.add(rsc)

        // Incline channel for the Garmin Connect IQ data field "T3 Incline".
        let incline = CBMutableCharacteristic(
            type: CBUUID(string: InclineBroadcast.characteristicUUID), properties: [.notify],
            value: nil, permissions: [.readable])
        let inclineService = CBMutableService(type: CBUUID(string: InclineBroadcast.serviceUUID), primary: true)
        inclineService.characteristics = [incline]
        inclineData = incline
        pendingServices += 1
        peripheral.add(inclineService)

        // FTMS relay (read-only: no Control Point)
        if relaysFTMS {
            let data = CBMutableCharacteristic(
                type: CBUUID(string: GATTUUID.treadmillData), properties: [.notify],
                value: nil, permissions: [.readable])
            let features = CBMutableCharacteristic(
                type: CBUUID(string: GATTUUID.fitnessMachineFeature), properties: [.read],
                value: Data(featureBytes), permissions: [.readable])
            let ftms = CBMutableService(type: CBUUID(string: GATTUUID.fitnessMachine), primary: true)
            ftms.characteristics = [data, features]
            ftmsData = data
            pendingServices += 1
            peripheral.add(ftms)
        }
    }

    public func peripheralManager(_ peripheral: CBPeripheralManager, didAdd service: CBService, error: Error?) {
        if let error {
            status = "Could not add \(service.uuid.uuidString) service: \(error.localizedDescription)"
            return
        }
        pendingServices -= 1
        guard pendingServices == 0 else { return }
        var uuids = [CBUUID(string: RunningSpeedCadence.serviceUUID)]
        if relaysFTMS { uuids.append(CBUUID(string: GATTUUID.fitnessMachine)) }
        peripheral.startAdvertising([
            CBAdvertisementDataLocalNameKey: localName,
            CBAdvertisementDataServiceUUIDsKey: uuids,
        ])
    }

    public func peripheralManagerDidStartAdvertising(_ peripheral: CBPeripheralManager, error: Error?) {
        if let error {
            status = "Advertising failed: \(error.localizedDescription)"
        } else {
            status = "Advertising as “\(localName)”" + (relaysFTMS ? " (foot pod + treadmill for Zwift)" : " – pair it on your watch as a foot pod")
        }
        onDiagnostic?(status)
    }

    public func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral, didSubscribeTo characteristic: CBCharacteristic) {
        switch GATTUUID.normalize(characteristic.uuid.uuidString) {
        case RunningSpeedCadence.measurementUUID:
            subscriberCount += 1
            onDiagnostic?("relay: watch subscribed to foot pod")
        case InclineBroadcast.characteristicUUID:
            inclineSubscriberCount += 1
            onDiagnostic?("relay: Garmin incline field subscribed")
        case GATTUUID.treadmillData:
            if !ftmsCentrals.contains(where: { $0.identifier == central.identifier }) { ftmsCentrals.append(central) }
            ftmsSubscriberCount = ftmsCentrals.count
            onDiagnostic?("relay: app subscribed to FTMS treadmill data (max \(central.maximumUpdateValueLength) bytes)")
        default:
            break
        }
        updateStatus()
    }

    public func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral, didUnsubscribeFrom characteristic: CBCharacteristic) {
        switch GATTUUID.normalize(characteristic.uuid.uuidString) {
        case RunningSpeedCadence.measurementUUID:
            subscriberCount = max(0, subscriberCount - 1)
            onDiagnostic?("relay: watch unsubscribed")
        case InclineBroadcast.characteristicUUID:
            inclineSubscriberCount = max(0, inclineSubscriberCount - 1)
            onDiagnostic?("relay: Garmin incline field unsubscribed")
        case GATTUUID.treadmillData:
            ftmsCentrals.removeAll { $0.identifier == central.identifier }
            ftmsSubscriberCount = ftmsCentrals.count
            onDiagnostic?("relay: app unsubscribed from FTMS")
        default:
            break
        }
        updateStatus()
    }
}
