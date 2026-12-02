import AppKit
import Combine
import Foundation
import T3BluetoothMac
import T3Core
import UniformTypeIdentifiers

enum AppInfo {
    static let version = "0.6.0"
}

enum SettingsKey {
    static let speedUnit = "speedUnit"
    static let distanceUnit = "distanceUnit"
    static let autoReconnect = "autoReconnect"
    static let diagnosticLogging = "diagnosticLogging"
    static let subscribeToAll = "subscribeToAllNotifying"
    static let rememberDevice = "rememberDevice"
    static let rememberedDeviceID = "rememberedDeviceID"
    static let exportAllScannedDevices = "exportAllScannedDevices"
    static let relayToZwift = "relayToZwift"
}

/// Application state: wires the Bluetooth layer (or the simulator) into the
/// metrics engine and the diagnostic recorder. Views never touch CoreBluetooth.
final class AppModel: ObservableObject {
    @Published private(set) var metrics = TreadmillMetrics()
    @Published private(set) var statistics = MetricsStatistics()
    @Published private(set) var events: [DiagnosticEvent] = []
    @Published private(set) var simulatorRunning = false
    @Published private(set) var simulatorSecond = 0
    /// True once simulated data has been shown in this session; exported captures are flagged.
    @Published private(set) var usedSimulator = false

    let bluetooth = BluetoothManager()
    let peripheralSimulator = SimulatedTreadmillPeripheral()
    /// Re-broadcasts treadmill speed/distance as a Bluetooth foot pod for the watch.
    let footPod = FootPodBridge()

    private var engine = MetricsEngine()
    private var recorder = DiagnosticRecorder()
    private var eventsDirty = false
    private var refreshTimer: Timer?
    private var simulatorTimer: Timer?
    private var simulatorSamples: [SimulatedSample] = []
    private var lastSourceState: ConnectionState = .idle

    private let defaults = UserDefaults.standard

    init() {
        defaults.register(defaults: [
            SettingsKey.speedUnit: SpeedUnit.kmh.rawValue,
            SettingsKey.distanceUnit: DistanceUnit.kilometers.rawValue,
            SettingsKey.autoReconnect: true,
            SettingsKey.diagnosticLogging: true,
            SettingsKey.subscribeToAll: true,
            SettingsKey.rememberDevice: true,
            SettingsKey.exportAllScannedDevices: false,
            SettingsKey.relayToZwift: false,
        ])
        bluetooth.onTreadmillData = { [weak self] bytes, time in self?.ingest(bytes, at: time) }
        bluetooth.onDiagnostic = { [weak self] kind, characteristic, bytes, message in
            self?.record(kind, characteristic: characteristic, bytes: bytes, message: message)
        }
        footPod.onDiagnostic = { [weak self] message in self?.record(.info, message: message) }
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.refresh() }
        record(.info, message: "T3 Garmin Bridge \(AppInfo.version) started (read-only mode)")
    }

    // MARK: Connection

    var connectionState: ConnectionState {
        simulatorRunning ? .streaming : bluetooth.connectionState
    }

    var rememberedDeviceID: String? {
        defaults.bool(forKey: SettingsKey.rememberDevice) ? defaults.string(forKey: SettingsKey.rememberedDeviceID) : nil
    }

    func connect(to deviceID: String? = nil) {
        stopSimulator()
        engine.reset()
        bluetooth.configuration.autoReconnect = defaults.bool(forKey: SettingsKey.autoReconnect)
        bluetooth.configuration.inspectDevicesWithoutTreadmillData = true
        bluetooth.subscribeToAllNotifying = defaults.bool(forKey: SettingsKey.subscribeToAll)
        bluetooth.connect(to: deviceID ?? rememberedDeviceID)
    }

    func disconnect() {
        bluetooth.disconnect()
    }

    // MARK: Foot pod bridge

    func startFootPod() {
        peripheralSimulator.stop() // only one simulated peripheral at a time
        footPod.start(relayToZwift: defaults.bool(forKey: SettingsKey.relayToZwift),
                      machineFeatures: bluetooth.features?.machineFeatures)
    }

    /// Applies a changed "relay to Zwift" choice by restarting the relay.
    func restartFootPodIfRunning() {
        guard footPod.isRunning else { return }
        footPod.stop()
        startFootPod()
    }

    func stopFootPod() {
        footPod.stop()
    }

    func forgetRememberedDevice() {
        defaults.removeObject(forKey: SettingsKey.rememberedDeviceID)
        objectWillChange.send()
    }

    // MARK: In-app simulator (no Bluetooth involved)

    func startSimulator() {
        bluetooth.disconnect()
        engine.reset()
        simulatorSamples = WorkoutSimulator().run()
        simulatorSecond = 0
        simulatorRunning = true
        usedSimulator = true
        record(.info, message: "SIMULATOR started: 30-minute workout (simulated data, not a treadmill)")
        simulatorTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.simulatorTick() }
        simulatorTick()
    }

    func stopSimulator() {
        guard simulatorRunning else { return }
        simulatorTimer?.invalidate()
        simulatorTimer = nil
        simulatorRunning = false
        record(.info, message: "SIMULATOR stopped at \(MetricFormat.duration(simulatorSecond))")
        refresh()
    }

    private func simulatorTick() {
        guard simulatorSecond < simulatorSamples.count else { stopSimulator(); return }
        let now = Date()
        for bytes in simulatorSamples[simulatorSecond].notifications {
            record(.notification, characteristic: GATTUUID.treadmillData, bytes: bytes, message: "SIMULATED")
            ingest(bytes, at: now)
        }
        simulatorSecond += 1
    }

    // MARK: Data path

    private func ingest(_ bytes: [UInt8], at time: Date) {
        for event in engine.ingest(raw: bytes, at: time) {
            switch event {
            case let .packetRejected(reason):
                record(.error, characteristic: GATTUUID.treadmillData, bytes: bytes, message: "packet rejected: \(reason)")
            case let .packetTruncated(group):
                // Logged once per session: a 20-byte limit would truncate every packet.
                if engine.statistics.packetsTruncated == 1 {
                    record(.error, characteristic: GATTUUID.treadmillData, bytes: bytes,
                           message: "packet truncated at \(group) (\(bytes.count) bytes) – using the complete fields; further truncations are counted, not logged")
                }
            case let .reportedDistanceIgnored(detail):
                record(.info, message: "showing calculated distance: \(detail)")
            case let .implausibleField(field):
                record(.error, characteristic: GATTUUID.treadmillData, bytes: bytes, message: "implausible value dropped: \(field)")
            case .sessionReset:
                record(.info, message: "treadmill distance went backwards: new workout session")
            }
        }
        refresh()
        // Forward live (non-stale) data only.
        if footPod.isRunning, !metrics.isStale, let speed = metrics.instantaneousSpeedKmh?.value {
            footPod.publish(speedKmh: speed, totalDistanceMeters: metrics.totalDistanceMeters?.value)
            footPod.publishIncline(metrics.inclinePercent?.value, speedKmh: speed)
        }
        // Zwift relay: forward the treadmill's own record (incl. incline) unchanged.
        if footPod.relaysFTMS, let packet = try? TreadmillDataParser.parse(bytes), packet.hasAnyDataField {
            footPod.relay(packet)
        }
    }

    func record(_ kind: DiagnosticEvent.Kind, characteristic: String? = nil, bytes: [UInt8]? = nil, message: String? = nil) {
        guard defaults.bool(forKey: SettingsKey.diagnosticLogging) || kind == .error || kind == .state else { return }
        recorder.record(kind, at: Date(), characteristic: characteristic, bytes: bytes, message: message)
        eventsDirty = true
    }

    func clearLog() {
        recorder.clear()
        events = []
        // The log no longer contains simulated data, so exports need not be flagged.
        if !simulatorRunning { usedSimulator = false }
    }

    private func refresh() {
        let state = connectionState
        metrics = engine.snapshot(at: Date(), connectionState: state)
        statistics = engine.statistics
        if eventsDirty {
            events = recorder.events
            eventsDirty = false
        }
        if state == .streaming, lastSourceState != .streaming, !simulatorRunning,
           defaults.bool(forKey: SettingsKey.rememberDevice), let id = bluetooth.connectedDeviceID {
            defaults.set(id, forKey: SettingsKey.rememberedDeviceID)
        }
        lastSourceState = state
    }

    // MARK: Export

    func makeExport() -> DiagnosticExport {
        let connected = bluetooth.connectedDeviceRecord()
        let allDevices = defaults.bool(forKey: SettingsKey.exportAllScannedDevices)
        // By default only FTMS advertisers and the connected device are exported, so a
        // capture shared publicly does not list neighbours' phones and headphones.
        let current = bluetooth.currentDevices()
        let devices = current.filter { allDevices || $0.advertisement.advertisesFTMS || $0.id == connected?.id }
        let hidden = current.count - devices.count
        return DiagnosticExport(
            appVersion: AppInfo.version,
            exportedAt: Date(),
            host: "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)",
            isSimulated: usedSimulator,
            notes: hidden > 0 ? "\(hidden) non-FTMS device(s) omitted from export" : nil,
            devices: devices,
            connectedDevice: connected,
            events: allDevices ? recorder.events
                : DiagnosticPrivacy.redactScanEvents(recorder.events, keepingDeviceIDs: Set(devices.map(\.id))))
    }

    func exportJSON() {
        save(defaultName: "t3-capture-\(Self.fileStamp()).json", type: .json) {
            try DiagnosticExporter.json(self.makeExport())
        }
    }

    func exportCSV() {
        save(defaultName: "t3-packets-\(Self.fileStamp()).csv", type: .commaSeparatedText) {
            Data(DiagnosticExporter.csv(self.recorder.events).utf8)
        }
    }

    private func save(defaultName: String, type: UTType, data: () throws -> Data) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = defaultName
        panel.allowedContentTypes = [type]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try data().write(to: url, options: .atomic)
            record(.info, message: "exported \(url.lastPathComponent)")
        } catch {
            record(.error, message: "export failed: \(error.localizedDescription)")
        }
    }

    private static func fileStamp() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: Date())
    }
}
