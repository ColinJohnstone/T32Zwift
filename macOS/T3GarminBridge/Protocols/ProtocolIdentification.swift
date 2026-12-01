/// Platform-independent snapshot of a peripheral's GATT database, produced by
/// the CoreBluetooth layer (or loaded from a diagnostic export).
public struct GATTCharacteristicInfo: Codable, Equatable, Sendable {
    public var uuid: String
    public var properties: [String]   // "read", "write", "writeWithoutResponse", "notify", "indicate", ...
    public var descriptors: [String]
    public var valueHex: String?      // last read value, if the characteristic was readable
    public var isNotifying: Bool

    public init(uuid: String, properties: [String], descriptors: [String] = [], valueHex: String? = nil, isNotifying: Bool = false) {
        self.uuid = GATTUUID.normalize(uuid)
        self.properties = properties
        self.descriptors = descriptors
        self.valueHex = valueHex
        self.isNotifying = isNotifying
    }

    public var name: String? { GATTUUID.name(for: uuid) }
    public var canNotify: Bool { properties.contains("notify") || properties.contains("indicate") }
    public var canRead: Bool { properties.contains("read") }
}

public struct GATTServiceInfo: Codable, Equatable, Sendable {
    public var uuid: String
    public var isPrimary: Bool
    public var characteristics: [GATTCharacteristicInfo]

    public init(uuid: String, isPrimary: Bool = true, characteristics: [GATTCharacteristicInfo] = []) {
        self.uuid = GATTUUID.normalize(uuid)
        self.isPrimary = isPrimary
        self.characteristics = characteristics
    }

    public var name: String? { GATTUUID.name(for: uuid) }
}

/// What protocol the treadmill appears to speak, decided from its GATT table.
public enum TreadmillProtocol: Equatable, Sendable, Codable {
    /// Standard FTMS with the Treadmill Data characteristic. The supported path.
    case ftmsTreadmill
    /// FTMS service present but no Treadmill Data (another machine type).
    case ftmsWithoutTreadmillData(characteristics: [String])
    /// Running Speed and Cadence (foot-pod style) service.
    case runningSpeedAndCadence
    /// Vendor-specific services with notifying characteristics; needs reverse engineering.
    case proprietary(candidateServices: [String], notifyingCharacteristics: [String])
    case unknown

    public var summary: String {
        switch self {
        case .ftmsTreadmill: return "Standard FTMS treadmill (0x1826 / 0x2ACD)"
        case let .ftmsWithoutTreadmillData(c): return "FTMS present but no Treadmill Data; characteristics: \(c.joined(separator: ", "))"
        case .runningSpeedAndCadence: return "Running Speed and Cadence (0x1814)"
        case let .proprietary(s, n): return "Proprietary: services \(s.joined(separator: ", ")); notifying \(n.joined(separator: ", "))"
        case .unknown: return "Unknown – no FTMS, RSC or vendor notifying characteristics"
        }
    }
}

public enum ProtocolIdentifier {
    public static func identify(_ services: [GATTServiceInfo]) -> TreadmillProtocol {
        if let ftms = services.first(where: { $0.uuid == GATTUUID.fitnessMachine }) {
            if ftms.characteristics.contains(where: { $0.uuid == GATTUUID.treadmillData }) {
                return .ftmsTreadmill
            }
            return .ftmsWithoutTreadmillData(characteristics: ftms.characteristics.map(\.uuid))
        }
        if services.contains(where: { $0.uuid == GATTUUID.runningSpeedAndCadence }) {
            return .runningSpeedAndCadence
        }
        let vendor = services.filter { !GATTUUID.isSIGAssigned($0.uuid) }
        let notifying = vendor.flatMap { $0.characteristics.filter(\.canNotify).map(\.uuid) }
        if !vendor.isEmpty, !notifying.isEmpty {
            return .proprietary(candidateServices: vendor.map(\.uuid), notifyingCharacteristics: notifying)
        }
        return .unknown
    }
}

/// Safety policy. The application is read-only: it may read characteristics
/// and enable notifications (CCCD write) but never writes characteristic
/// values. Subscribing to the Control Point is also refused because its
/// indications are only meaningful after taking control of the machine.
public enum ReadOnlyPolicy {
    public static func mayWriteCharacteristicValue(_ uuid: String) -> Bool { false }

    public static func maySubscribe(to uuid: String) -> Bool {
        GATTUUID.normalize(uuid) != GATTUUID.fitnessMachineControlPoint
    }
}
