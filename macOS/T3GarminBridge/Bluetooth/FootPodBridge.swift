import Combine
import CoreBluetooth
import Foundation
import T3Core

/// Makes the Mac look like a standard Bluetooth running foot pod
/// (Running Speed and Cadence, 0x1814) named "T3 Footpod", carrying the
/// treadmill's live speed and distance. Garmin watches pair it like any
/// other sensor, so the native Treadmill / Indoor Run activity records it.
///
/// Notes:
///  * Data is sent only when a real treadmill packet arrives (`publish`), so
///    if the treadmill stops sending, the watch sees the pod go quiet rather
///    than receiving invented values.
///  * Cadence is sent as 0: the treadmill does not measure it.
///  * Incline cannot be carried: RSC has no incline field.
///  * While running, the Mac is kept from idle-sleeping (the lid must stay open).
public final class FootPodBridge: NSObject, ObservableObject {
    @Published public private(set) var isRunning = false
    @Published public private(set) var status = "Off"
    @Published public private(set) var subscriberCount = 0
    @Published public private(set) var lastSentSpeedKmh: Double?
    @Published public private(set) var packetsSent = 0

    public let localName = "T3 Footpod"

    /// Optional diagnostics hook: message.
    public var onDiagnostic: ((String) -> Void)?

    private var manager: CBPeripheralManager?
    private var measurement: CBMutableCharacteristic?
    private var sleepActivity: NSObjectProtocol?

    public override init() { super.init() }

    public func start() {
        guard manager == nil else { return }
        isRunning = true
        status = "Waiting for Bluetooth…"
        sleepActivity = ProcessInfo.processInfo.beginActivity(
            options: [.idleSystemSleepDisabled, .userInitiated],
            reason: "Broadcasting treadmill data to the watch")
        manager = CBPeripheralManager(delegate: self, queue: nil)
        onDiagnostic?("foot pod bridge started")
    }

    public func stop() {
        manager?.stopAdvertising()
        manager?.removeAllServices()
        manager = nil
        measurement = nil
        if let activity = sleepActivity {
            ProcessInfo.processInfo.endActivity(activity)
            sleepActivity = nil
        }
        isRunning = false
        subscriberCount = 0
        lastSentSpeedKmh = nil
        status = "Off"
        onDiagnostic?("foot pod bridge stopped")
    }

    /// Call once per real treadmill update.
    public func publish(speedKmh: Double, totalDistanceMeters: Double?) {
        guard let manager, let measurement, subscriberCount > 0 else { return }
        let bytes = RunningSpeedCadence.encodeMeasurement(speedKmh: speedKmh, totalDistanceMeters: totalDistanceMeters)
        // If the transmit queue is full the update is dropped; the next one follows in ~1 s.
        if manager.updateValue(Data(bytes), for: measurement, onSubscribedCentrals: nil) {
            packetsSent += 1
            lastSentSpeedKmh = speedKmh
            status = String(format: "Watch connected – sending %.1f km/h", speedKmh)
        }
    }
}

extension FootPodBridge: CBPeripheralManagerDelegate {

    public func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        guard peripheral.state == .poweredOn else {
            status = "Bluetooth not available (\(peripheral.state.rawValue))"
            return
        }
        let measurement = CBMutableCharacteristic(
            type: CBUUID(string: RunningSpeedCadence.measurementUUID), properties: [.notify],
            value: nil, permissions: [.readable])
        let feature = CBMutableCharacteristic(
            type: CBUUID(string: RunningSpeedCadence.featureUUID), properties: [.read],
            value: Data(RunningSpeedCadence.featureValue), permissions: [.readable])
        let location = CBMutableCharacteristic(
            type: CBUUID(string: RunningSpeedCadence.sensorLocationUUID), properties: [.read],
            value: Data(RunningSpeedCadence.sensorLocationValue), permissions: [.readable])
        let service = CBMutableService(type: CBUUID(string: RunningSpeedCadence.serviceUUID), primary: true)
        service.characteristics = [measurement, feature, location]
        self.measurement = measurement
        peripheral.add(service)
    }

    public func peripheralManager(_ peripheral: CBPeripheralManager, didAdd service: CBService, error: Error?) {
        if let error {
            status = "Could not add foot pod service: \(error.localizedDescription)"
            return
        }
        peripheral.startAdvertising([
            CBAdvertisementDataLocalNameKey: localName,
            CBAdvertisementDataServiceUUIDsKey: [CBUUID(string: RunningSpeedCadence.serviceUUID)],
        ])
    }

    public func peripheralManagerDidStartAdvertising(_ peripheral: CBPeripheralManager, error: Error?) {
        if let error {
            status = "Advertising failed: \(error.localizedDescription)"
        } else {
            status = "Advertising as “\(localName)” – pair it on your watch as a foot pod"
        }
        onDiagnostic?(status)
    }

    public func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral, didSubscribeTo characteristic: CBCharacteristic) {
        subscriberCount += 1
        status = "Watch connected – waiting for treadmill data"
        onDiagnostic?("foot pod: watch subscribed")
    }

    public func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral, didUnsubscribeFrom characteristic: CBCharacteristic) {
        subscriberCount = max(0, subscriberCount - 1)
        if subscriberCount == 0 {
            status = "Advertising as “\(localName)” – watch disconnected"
        }
        onDiagnostic?("foot pod: watch unsubscribed")
    }
}
