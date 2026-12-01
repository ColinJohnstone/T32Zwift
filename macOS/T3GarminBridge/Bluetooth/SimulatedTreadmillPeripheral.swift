import Combine
import CoreBluetooth
import Foundation
import T3Core

/// Turns the Mac into a SIMULATED FTMS treadmill (BLE peripheral) that replays
/// the 30-minute workout. Lets the Garmin app be developed and tested on the
/// watch without the real T3.
///
/// Limitations: macOS peripherals can advertise only a local name and service
/// UUIDs (no FTMS service data), so centrals must accept "advertises 0x1826"
/// as a treadmill candidate. The advertised name "T3 SIM" makes it obvious
/// that the data is simulated.
public final class SimulatedTreadmillPeripheral: NSObject, ObservableObject {
    @Published public private(set) var status = "Stopped"
    @Published public private(set) var isRunning = false
    @Published public private(set) var subscriberCount = 0
    @Published public private(set) var elapsedSeconds = 0
    @Published public private(set) var currentSpeedKmh = 0.0

    public let localName = "T3 SIM"

    private var manager: CBPeripheralManager?
    private var treadmillData: CBMutableCharacteristic?
    private var samples: [SimulatedSample] = []
    private var timer: Timer?
    private var queue: [Data] = []

    public override init() { super.init() }

    public func start() {
        guard manager == nil else { return }
        samples = WorkoutSimulator().run()
        elapsedSeconds = 0
        isRunning = true
        status = "Waiting for Bluetooth…"
        manager = CBPeripheralManager(delegate: self, queue: nil)
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
        manager?.stopAdvertising()
        manager?.removeAllServices()
        manager = nil
        queue.removeAll()
        isRunning = false
        subscriberCount = 0
        status = "Stopped"
    }

    private func tick() {
        guard let manager, let characteristic = treadmillData else { return }
        guard elapsedSeconds < samples.count else {
            status = "Workout finished (30:00)"
            timer?.invalidate()
            return
        }
        let sample = samples[elapsedSeconds]
        currentSpeedKmh = sample.speedKmh
        queue.append(contentsOf: sample.notifications.map { Data($0) })
        flush(manager, characteristic)
        elapsedSeconds += 1
    }

    private func flush(_ manager: CBPeripheralManager, _ characteristic: CBMutableCharacteristic) {
        while let next = queue.first {
            // false = transmit queue full; peripheralManagerIsReady(toUpdateSubscribers:) resumes.
            guard manager.updateValue(next, for: characteristic, onSubscribedCentrals: nil) else { return }
            queue.removeFirst()
        }
    }
}

extension SimulatedTreadmillPeripheral: CBPeripheralManagerDelegate {

    public func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        guard peripheral.state == .poweredOn else {
            status = "Bluetooth not available (\(peripheral.state.rawValue))"
            return
        }
        // Fitness Machine Feature: Total Distance | Inclination | Elapsed Time (0x0000100C), no targets.
        let feature = CBMutableCharacteristic(type: CBUUID(string: GATTUUID.fitnessMachineFeature), properties: [.read],
                                              value: Data([0x0C, 0x10, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]),
                                              permissions: [.readable])
        let data = CBMutableCharacteristic(type: CBUUID(string: GATTUUID.treadmillData), properties: [.notify],
                                           value: nil, permissions: [.readable])
        let service = CBMutableService(type: CBUUID(string: GATTUUID.fitnessMachine), primary: true)
        service.characteristics = [feature, data]
        treadmillData = data
        peripheral.add(service)
    }

    public func peripheralManager(_ peripheral: CBPeripheralManager, didAdd service: CBService, error: Error?) {
        if let error {
            status = "Could not add FTMS service: \(error.localizedDescription)"
            return
        }
        peripheral.startAdvertising([
            CBAdvertisementDataLocalNameKey: localName,
            CBAdvertisementDataServiceUUIDsKey: [CBUUID(string: GATTUUID.fitnessMachine)],
        ])
    }

    public func peripheralManagerDidStartAdvertising(_ peripheral: CBPeripheralManager, error: Error?) {
        status = error.map { "Advertising failed: \($0.localizedDescription)" } ?? "Advertising as “\(localName)” – waiting for a subscriber"
    }

    public func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral, didSubscribeTo characteristic: CBCharacteristic) {
        subscriberCount += 1
        status = "Streaming simulated workout to \(subscriberCount) subscriber(s)"
        if timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        }
    }

    public func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral, didUnsubscribeFrom characteristic: CBCharacteristic) {
        subscriberCount = max(0, subscriberCount - 1)
        if subscriberCount == 0 {
            timer?.invalidate()
            timer = nil
            status = "Subscriber left – paused at \(MetricFormat.duration(elapsedSeconds))"
        }
    }

    public func peripheralManagerIsReady(toUpdateSubscribers peripheral: CBPeripheralManager) {
        if let characteristic = treadmillData { flush(peripheral, characteristic) }
    }
}
