/// User-visible connection state, shared by the Mac and Garmin apps.
public enum ConnectionState: Equatable, Codable, Sendable {
    case idle
    case bluetoothUnavailable(reason: String)
    case scanning
    case connecting(deviceID: String)
    case discoveringServices
    case subscribing
    /// Connected and subscribed; waiting for the first Treadmill Data packet.
    case waitingForData
    case streaming
    /// Connected but no packet within the staleness window.
    case stale
    /// Connected to a device WITHOUT Treadmill Data (0x2ACD): staying connected
    /// and subscribed to everything so a proprietary protocol can be captured.
    case inspecting
    case reconnecting(attempt: Int, delaySeconds: Double)
    case failed(reason: String)

    public var label: String {
        switch self {
        case .idle: return "Not connected"
        case let .bluetoothUnavailable(reason): return "Bluetooth unavailable (\(reason))"
        case .scanning: return "Searching for treadmill…"
        case .connecting: return "Connecting…"
        case .discoveringServices: return "Discovering services…"
        case .subscribing: return "Subscribing…"
        case .waitingForData: return "Connected – waiting for data"
        case .streaming: return "Connected"
        case .stale: return "Connected – no recent data"
        case .inspecting: return "Connected – inspecting (not a standard FTMS treadmill)"
        case let .reconnecting(attempt, delay): return "Reconnecting (attempt \(attempt), \(Int(delay)) s)"
        case let .failed(reason): return "Failed: \(reason)"
        }
    }

    /// Only `.streaming` means displayed values are live.
    public var isLive: Bool { self == .streaming }
}
