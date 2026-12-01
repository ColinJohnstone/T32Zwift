/// Platform-independent connection lifecycle.
///
/// The state machine owns *decisions* (when to scan, connect, time out,
/// back off and reconnect). The Bluetooth layer owns *I/O*: it feeds events in
/// and executes the returned commands. Timers are commands too, so the whole
/// lifecycle is testable without Bluetooth hardware or a real clock.
///
/// The Garmin app implements the same transitions in Monkey C
/// (Garmin/T3GarminBridge/source/ConnectionManager.mc).
public struct ConnectionStateMachine: Sendable {

    public enum TimerKind: String, Equatable, Sendable, Codable {
        case scan, connect, discovery, subscribe, firstData, stale, dataLost, reconnect
    }

    public enum Event: Equatable, Sendable {
        /// Begin. `targetID` = a remembered peripheral identifier, or nil to
        /// accept the first device advertising an FTMS treadmill.
        case start(targetID: String?)
        case stop
        case bluetoothAvailability(available: Bool, reason: String)
        case discovered(deviceID: String, advertisesTreadmill: Bool)
        case connected
        case connectFailed(reason: String)
        case servicesDiscovered(hasTreadmillData: Bool)
        case subscribed
        case subscribeFailed(reason: String)
        case dataReceived
        case disconnected(reason: String?)
        case timerFired(TimerKind)
    }

    public enum Command: Equatable, Sendable {
        case startScan
        case stopScan
        case connect(deviceID: String)
        case cancelConnection(deviceID: String)
        case discoverServices
        /// Enable notifications on Treadmill Data (+ Status/Training Status if present).
        /// This is a CCCD descriptor write, the ONLY write this project performs.
        case subscribe
        /// Replace any running timer with this one.
        case setTimer(TimerKind, seconds: Double)
        case cancelTimer
    }

    public struct Configuration: Sendable, Equatable {
        public var scanTimeout: Double = 30
        public var connectTimeout: Double = 10
        public var discoveryTimeout: Double = 10
        public var subscribeTimeout: Double = 5
        public var firstDataTimeout: Double = 10
        public var staleAfter: Double = 3
        /// After this long without data while connected, drop and reconnect.
        public var dataLostAfter: Double = 15
        public var autoReconnect = true
        public var reconnectBaseDelay: Double = 1
        public var reconnectMaxDelay: Double = 30
        /// 0 = retry forever.
        public var maxReconnectAttempts = 0
        /// When a device has no Treadmill Data characteristic, stay connected
        /// and subscribe to every notifying characteristic (diagnostics)
        /// instead of disconnecting. Used by the Mac app; never retries.
        public var inspectDevicesWithoutTreadmillData = false

        public init() {}
    }

    public let configuration: Configuration
    public private(set) var state: ConnectionState = .idle
    public private(set) var targetID: String?
    public private(set) var connectedDeviceID: String?
    public private(set) var reconnectAttempt = 0
    private var bluetoothAvailable = true
    private var active = false

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
    }

    /// Exponential backoff: base * 2^(attempt-1), capped.
    public func reconnectDelay(forAttempt attempt: Int) -> Double {
        let exp = configuration.reconnectBaseDelay * Double(1 << min(max(attempt - 1, 0), 16))
        return min(exp, configuration.reconnectMaxDelay)
    }

    @discardableResult
    public mutating func handle(_ event: Event) -> [Command] {
        switch (event, state) {

        case let (.start(target), _):
            active = true
            targetID = target
            reconnectAttempt = 0
            return beginAcquire()

        case (.stop, _):
            active = false
            var cmds: [Command] = [.cancelTimer, .stopScan]
            if let id = connectedDeviceID ?? pendingDeviceID { cmds.append(.cancelConnection(deviceID: id)) }
            connectedDeviceID = nil
            state = .idle
            return cmds

        case let (.bluetoothAvailability(available, reason), _):
            bluetoothAvailable = available
            guard active else { return [] }
            if !available {
                connectedDeviceID = nil
                state = .bluetoothUnavailable(reason: reason)
                return [.cancelTimer]
            }
            if case .bluetoothUnavailable = state { return beginAcquire() }
            return []

        case let (.discovered(id, isTreadmill), .scanning):
            let matches = targetID.map { $0 == id } ?? isTreadmill
            guard matches else { return [] }
            state = .connecting(deviceID: id)
            return [.stopScan, .connect(deviceID: id), .setTimer(.connect, seconds: configuration.connectTimeout)]

        case let (.connected, .connecting(id)):
            connectedDeviceID = id
            targetID = id // remember for reconnects
            state = .discoveringServices
            return [.discoverServices, .setTimer(.discovery, seconds: configuration.discoveryTimeout)]

        case let (.servicesDiscovered(hasTreadmillData), .discoveringServices):
            guard hasTreadmillData else {
                if configuration.inspectDevicesWithoutTreadmillData {
                    // Keep the link so vendor notifications can be captured; no reconnect loop.
                    active = false
                    state = .inspecting
                    return [.cancelTimer, .subscribe]
                }
                // Not an FTMS treadmill (or proprietary protocol). Do not retry blindly.
                active = false
                let id = connectedDeviceID
                connectedDeviceID = nil
                state = .failed(reason: "Treadmill Data (0x2ACD) not found – see diagnostics")
                return [.cancelTimer] + (id.map { [.cancelConnection(deviceID: $0)] } ?? [])
            }
            state = .subscribing
            return [.subscribe, .setTimer(.subscribe, seconds: configuration.subscribeTimeout)]

        case (.subscribed, .subscribing):
            state = .waitingForData
            return [.setTimer(.firstData, seconds: configuration.firstDataTimeout)]

        case (.dataReceived, .waitingForData), (.dataReceived, .streaming), (.dataReceived, .stale):
            state = .streaming
            reconnectAttempt = 0
            return [.setTimer(.stale, seconds: configuration.staleAfter)]

        case (.timerFired(.stale), .streaming):
            state = .stale
            return [.setTimer(.dataLost, seconds: configuration.dataLostAfter - configuration.staleAfter)]

        case (.timerFired(.dataLost), .stale),
             (.timerFired(.firstData), .waitingForData),
             (.timerFired(.discovery), .discoveringServices),
             (.timerFired(.subscribe), .subscribing):
            // Link is up but unusable: drop it and go through reconnect.
            let id = connectedDeviceID
            connectedDeviceID = nil
            return (id.map { [.cancelConnection(deviceID: $0)] } ?? []) + scheduleReconnect()

        case let (.subscribeFailed(reason), .subscribing):
            let id = connectedDeviceID
            connectedDeviceID = nil
            state = .failed(reason: "Subscribe failed: \(reason)")
            active = false
            return [.cancelTimer] + (id.map { [.cancelConnection(deviceID: $0)] } ?? [])

        case let (.timerFired(.connect), .connecting(id)):
            return [.cancelConnection(deviceID: id)] + scheduleReconnect()

        case (.connectFailed, .connecting):
            return scheduleReconnect()

        case (.timerFired(.scan), .scanning):
            return [.stopScan] + scheduleReconnect()

        case (.disconnected, _):
            connectedDeviceID = nil
            guard active else { state = .idle; return [] }
            switch state {
            case .reconnecting, .failed, .idle, .bluetoothUnavailable: return []
            default: return scheduleReconnect()
            }

        case (.timerFired(.reconnect), .reconnecting):
            return beginAcquire()

        default:
            // Stale timer kinds, duplicate callbacks, events in the wrong state: ignore.
            return []
        }
    }

    private var pendingDeviceID: String? {
        if case let .connecting(id) = state { return id }
        return nil
    }

    private mutating func beginAcquire() -> [Command] {
        guard bluetoothAvailable else {
            state = .bluetoothUnavailable(reason: "powered off or unauthorised")
            return [.cancelTimer]
        }
        state = .scanning
        // Scanning even when the target is known: CoreBluetooth and Connect IQ
        // both need a fresh advertisement after the treadmill power-cycles.
        return [.startScan, .setTimer(.scan, seconds: configuration.scanTimeout)]
    }

    private mutating func scheduleReconnect() -> [Command] {
        guard active, configuration.autoReconnect else {
            state = .failed(reason: "Connection lost")
            active = false
            return [.cancelTimer]
        }
        reconnectAttempt += 1
        if configuration.maxReconnectAttempts > 0, reconnectAttempt > configuration.maxReconnectAttempts {
            state = .failed(reason: "Gave up after \(configuration.maxReconnectAttempts) reconnect attempts")
            active = false
            return [.cancelTimer]
        }
        let delay = reconnectDelay(forAttempt: reconnectAttempt)
        state = .reconnecting(attempt: reconnectAttempt, delaySeconds: delay)
        return [.setTimer(.reconnect, seconds: delay)]
    }
}
