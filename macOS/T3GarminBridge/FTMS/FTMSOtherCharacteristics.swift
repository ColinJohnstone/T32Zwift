// Decoders for the non-streaming FTMS characteristics. All are read-only
// from this project's point of view.

// MARK: - Fitness Machine Feature (0x2ACC)

public struct FitnessMachineFeatures: Equatable, Sendable, Codable {
    public let machineFeatures: UInt32
    public let targetSettingFeatures: UInt32

    static let machineFeatureNames: [(bit: Int, name: String)] = [
        (0, "Average Speed"), (1, "Cadence"), (2, "Total Distance"), (3, "Inclination"),
        (4, "Elevation Gain"), (5, "Pace"), (6, "Step Count"), (7, "Resistance Level"),
        (8, "Stride Count"), (9, "Expended Energy"), (10, "Heart Rate Measurement"),
        (11, "Metabolic Equivalent"), (12, "Elapsed Time"), (13, "Remaining Time"),
        (14, "Power Measurement"), (15, "Force on Belt and Power Output"), (16, "User Data Retention"),
    ]

    static let targetSettingNames: [(bit: Int, name: String)] = [
        (0, "Speed Target"), (1, "Inclination Target"), (2, "Resistance Target"), (3, "Power Target"),
        (4, "Heart Rate Target"), (5, "Targeted Expended Energy"), (6, "Targeted Step Number"),
        (7, "Targeted Stride Number"), (8, "Targeted Distance"), (9, "Targeted Training Time"),
        (10, "Targeted Time in Two HR Zones"), (11, "Targeted Time in Three HR Zones"),
        (12, "Targeted Time in Five HR Zones"), (13, "Indoor Bike Simulation"),
        (14, "Wheel Circumference"), (15, "Spin Down Control"), (16, "Targeted Cadence"),
    ]

    public var supportedMachineFeatures: [String] {
        Self.machineFeatureNames.filter { machineFeatures & (1 << UInt32($0.bit)) != 0 }.map(\.name)
    }
    public var supportedTargetSettings: [String] {
        Self.targetSettingNames.filter { targetSettingFeatures & (1 << UInt32($0.bit)) != 0 }.map(\.name)
    }
    public var supportsTotalDistance: Bool { machineFeatures & (1 << 2) != 0 }
    public var supportsInclination: Bool { machineFeatures & (1 << 3) != 0 }
    public var supportsElapsedTime: Bool { machineFeatures & (1 << 12) != 0 }

    public static func parse(_ bytes: [UInt8]) throws -> FitnessMachineFeatures {
        guard !bytes.isEmpty else { throw FTMSParseError.empty }
        var r = ByteReader(bytes)
        return FitnessMachineFeatures(machineFeatures: try r.uint32("fitnessMachineFeatures"),
                                      targetSettingFeatures: try r.uint32("targetSettingFeatures"))
    }
}

// MARK: - Supported Speed Range (0x2AD4) / Supported Inclination Range (0x2AD5)

public struct SupportedRange: Equatable, Sendable, Codable {
    public let minimum: Double
    public let maximum: Double
    public let increment: Double

    /// Speed values are uint16 in 0.01 km/h.
    public static func parseSpeed(_ bytes: [UInt8]) throws -> SupportedRange {
        guard !bytes.isEmpty else { throw FTMSParseError.empty }
        var r = ByteReader(bytes)
        return SupportedRange(minimum: Double(try r.uint16("minimumSpeed")) / 100,
                              maximum: Double(try r.uint16("maximumSpeed")) / 100,
                              increment: Double(try r.uint16("minimumIncrement")) / 100)
    }

    /// Inclination min/max are sint16 in 0.1 %, increment uint16 in 0.1 %.
    public static func parseInclination(_ bytes: [UInt8]) throws -> SupportedRange {
        guard !bytes.isEmpty else { throw FTMSParseError.empty }
        var r = ByteReader(bytes)
        return SupportedRange(minimum: Double(try r.int16("minimumInclination")) / 10,
                              maximum: Double(try r.int16("maximumInclination")) / 10,
                              increment: Double(try r.uint16("minimumIncrement")) / 10)
    }
}

// MARK: - Fitness Machine Status (0x2ADA)

public enum FitnessMachineStatus: Equatable, Sendable, Codable {
    case reset
    case stoppedByUser
    case pausedByUser
    case stoppedBySafetyKey
    case startedOrResumedByUser
    case targetSpeedChanged(kmh: Double)
    case targetInclineChanged(percent: Double)
    case controlPermissionLost
    case other(opCode: UInt8, parameterHex: String)

    public var summary: String {
        switch self {
        case .reset: return "Reset"
        case .stoppedByUser: return "Stopped by user"
        case .pausedByUser: return "Paused by user"
        case .stoppedBySafetyKey: return "Stopped by safety key"
        case .startedOrResumedByUser: return "Started / resumed by user"
        case let .targetSpeedChanged(kmh): return "Target speed changed to \(kmh) km/h"
        case let .targetInclineChanged(p): return "Target incline changed to \(p) %"
        case .controlPermissionLost: return "Control permission lost"
        case let .other(op, hex): return String(format: "Status op 0x%02X", op) + (hex.isEmpty ? "" : " params \(hex)")
        }
    }

    public static func parse(_ bytes: [UInt8]) throws -> FitnessMachineStatus {
        guard !bytes.isEmpty else { throw FTMSParseError.empty }
        var r = ByteReader(bytes)
        let op = try r.uint8("opCode")
        switch op {
        case 0x01: return .reset
        case 0x02:
            let control = try r.uint8("stopOrPauseControl")
            return control == 0x02 ? .pausedByUser : .stoppedByUser
        case 0x03: return .stoppedBySafetyKey
        case 0x04: return .startedOrResumedByUser
        case 0x05: return .targetSpeedChanged(kmh: Double(try r.uint16("newTargetSpeed")) / 100)
        case 0x06: return .targetInclineChanged(percent: Double(try r.int16("newTargetIncline")) / 10)
        case 0xFF: return .controlPermissionLost
        default: return .other(opCode: op, parameterHex: Hex.encode(Array(bytes.dropFirst())))
        }
    }
}

// MARK: - Training Status (0x2AD3)

public struct TrainingStatus: Equatable, Sendable, Codable {
    public let code: UInt8
    public let text: String?

    static let names: [UInt8: String] = [
        0x00: "Other", 0x01: "Idle", 0x02: "Warming Up", 0x03: "Low Intensity Interval",
        0x04: "High Intensity Interval", 0x05: "Recovery Interval", 0x06: "Isometric",
        0x07: "Heart Rate Control", 0x08: "Fitness Test", 0x09: "Speed Outside Control Region - Low",
        0x0A: "Speed Outside Control Region - High", 0x0B: "Cool Down", 0x0C: "Watt Control",
        0x0D: "Manual Mode (Quick Start)", 0x0E: "Pre-Workout", 0x0F: "Post-Workout",
    ]

    public var name: String { Self.names[code] ?? String(format: "Reserved (0x%02X)", code) }

    public static func parse(_ bytes: [UInt8]) throws -> TrainingStatus {
        guard !bytes.isEmpty else { throw FTMSParseError.empty }
        var r = ByteReader(bytes)
        let flags = try r.uint8("flags")
        let code = try r.uint8("trainingStatus")
        var text: String?
        if flags & 0x01 != 0, r.remaining > 0 {
            text = String(decoding: bytes[r.offset...], as: UTF8.self)
        }
        return TrainingStatus(code: code, text: text)
    }
}

// MARK: - FTMS advertisement service data (FTMS 1.0 section 3.1.1)

/// Service Data AD type for UUID 0x1826: Flags (uint8) + Fitness Machine Type (uint16).
/// Lets the scanner recognise a treadmill before connecting.
public struct FTMSAdvertisementData: Equatable, Sendable, Codable {
    public let fitnessMachineAvailable: Bool
    public let machineTypeBits: UInt16

    public var isTreadmill: Bool { machineTypeBits & 0x0001 != 0 }

    public var machineTypes: [String] {
        let names = ["Treadmill", "Cross Trainer", "Step Climber", "Stair Climber", "Rower", "Indoor Bike"]
        return names.enumerated().filter { machineTypeBits & (1 << UInt16($0.offset)) != 0 }.map(\.element)
    }

    public static func parse(_ bytes: [UInt8]) throws -> FTMSAdvertisementData {
        guard !bytes.isEmpty else { throw FTMSParseError.empty }
        var r = ByteReader(bytes)
        let flags = try r.uint8("flags")
        let type = try r.uint16("fitnessMachineType")
        return FTMSAdvertisementData(fitnessMachineAvailable: flags & 0x01 != 0, machineTypeBits: type)
    }
}
