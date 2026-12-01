import Foundation

/// Diagnostic capture produced by the Mac app and uploaded to the cloud
/// environment for analysis (see Tools/Diagnostics/analyze_export.py and
/// Shared/ProtocolDocumentation/DIAGNOSTIC_EXPORT_FORMAT.md).
///
/// Schema changes must bump `schemaVersion` and update the Python analyser.
public struct DiagnosticExport: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion = DiagnosticExport.currentSchemaVersion
    public var tool: String = "T3GarminBridge-macOS"
    public var appVersion: String
    public var exportedAt: Date
    public var host: String
    /// True when any data came from the simulator. Simulated data must never
    /// be mistaken for a real treadmill capture.
    public var isSimulated: Bool
    public var notes: String?
    public var devices: [DiscoveredDeviceRecord]
    public var connectedDevice: ConnectedDeviceRecord?
    public var events: [DiagnosticEvent]

    public init(appVersion: String, exportedAt: Date, host: String, isSimulated: Bool, notes: String? = nil,
                devices: [DiscoveredDeviceRecord] = [], connectedDevice: ConnectedDeviceRecord? = nil,
                events: [DiagnosticEvent] = []) {
        self.appVersion = appVersion
        self.exportedAt = exportedAt
        self.host = host
        self.isSimulated = isSimulated
        self.notes = notes
        self.devices = devices
        self.connectedDevice = connectedDevice
        self.events = events
    }
}

public struct AdvertisementRecord: Codable, Equatable, Sendable {
    public var localName: String?
    public var serviceUUIDs: [String]
    public var serviceDataHex: [String: String]
    public var manufacturerDataHex: String?
    public var txPowerLevel: Int?
    public var isConnectable: Bool?

    public init(localName: String? = nil, serviceUUIDs: [String] = [], serviceDataHex: [String: String] = [:],
                manufacturerDataHex: String? = nil, txPowerLevel: Int? = nil, isConnectable: Bool? = nil) {
        self.localName = localName
        self.serviceUUIDs = serviceUUIDs.map(GATTUUID.normalize)
        self.serviceDataHex = Dictionary(uniqueKeysWithValues: serviceDataHex.map { (GATTUUID.normalize($0.key), $0.value) })
        self.manufacturerDataHex = manufacturerDataHex
        self.txPowerLevel = txPowerLevel
        self.isConnectable = isConnectable
    }

    /// Decoded FTMS service data, if advertised.
    public var ftms: FTMSAdvertisementData? {
        serviceDataHex[GATTUUID.fitnessMachine].flatMap(Hex.decode).flatMap { try? FTMSAdvertisementData.parse($0) }
    }

    public var advertisesFTMS: Bool { serviceUUIDs.contains(GATTUUID.fitnessMachine) || ftms != nil }

    /// Treadmill if the FTMS service data says so; if service data is absent,
    /// any FTMS advertiser is treated as a candidate.
    public var looksLikeTreadmill: Bool { ftms?.isTreadmill ?? advertisesFTMS }
}

public struct DiscoveredDeviceRecord: Codable, Equatable, Sendable, Identifiable {
    /// CoreBluetooth peripheral identifier. Random per Mac; not portable to the watch.
    public var id: String
    public var name: String?
    public var rssi: Int
    public var firstSeen: Date
    public var lastSeen: Date
    public var advertisement: AdvertisementRecord

    public init(id: String, name: String?, rssi: Int, firstSeen: Date, lastSeen: Date, advertisement: AdvertisementRecord) {
        self.id = id; self.name = name; self.rssi = rssi
        self.firstSeen = firstSeen; self.lastSeen = lastSeen; self.advertisement = advertisement
    }
}

public struct ConnectedDeviceRecord: Codable, Equatable, Sendable {
    public var id: String
    public var name: String?
    public var services: [GATTServiceInfo]
    public var identifiedProtocol: TreadmillProtocol
    public var deviceInformation: [String: String]
    public var features: FitnessMachineFeatures?
    public var speedRange: SupportedRange?
    public var inclinationRange: SupportedRange?

    public init(id: String, name: String?, services: [GATTServiceInfo], deviceInformation: [String: String] = [:],
                features: FitnessMachineFeatures? = nil, speedRange: SupportedRange? = nil, inclinationRange: SupportedRange? = nil) {
        self.id = id; self.name = name; self.services = services
        self.identifiedProtocol = ProtocolIdentifier.identify(services)
        self.deviceInformation = deviceInformation
        self.features = features; self.speedRange = speedRange; self.inclinationRange = inclinationRange
    }
}

public struct DiagnosticEvent: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        case state, scan, connect, disconnect, discovery, read, notification, subscribe, error, info
    }

    public var id: Int
    public var timestamp: Date
    public var kind: Kind
    public var characteristic: String?
    public var hex: String?
    public var message: String?
    /// Human-readable decode (or decode error) of `hex`, filled for known characteristics.
    public var decoded: String?

    public init(id: Int, timestamp: Date, kind: Kind, characteristic: String? = nil, hex: String? = nil,
                message: String? = nil, decoded: String? = nil) {
        self.id = id; self.timestamp = timestamp; self.kind = kind
        self.characteristic = characteristic.map(GATTUUID.normalize)
        self.hex = hex; self.message = message; self.decoded = decoded
    }
}

/// Collects events with a bounded buffer.
public struct DiagnosticRecorder: Sendable {
    public private(set) var events: [DiagnosticEvent] = []
    public var capacity: Int
    private var nextID = 0

    public init(capacity: Int = 50_000) { self.capacity = capacity }

    public mutating func record(_ kind: DiagnosticEvent.Kind, at time: Date, characteristic: String? = nil,
                                bytes: [UInt8]? = nil, message: String? = nil) {
        let hex = bytes.map(Hex.encode)
        let decoded = bytes.flatMap { b in characteristic.map { CharacteristicDecoder.describe(uuid: $0, bytes: b) } } ?? nil
        events.append(DiagnosticEvent(id: nextID, timestamp: time, kind: kind, characteristic: characteristic,
                                      hex: hex, message: message, decoded: decoded))
        nextID += 1
        if events.count > capacity { events.removeFirst(events.count - capacity) }
    }

    public mutating func clear() { events.removeAll() }
}

/// One-line human-readable decode for known characteristics.
public enum CharacteristicDecoder {
    public static func describe(uuid: String, bytes: [UInt8]) -> String? {
        do {
            switch GATTUUID.normalize(uuid) {
            case GATTUUID.treadmillData:
                let p = try TreadmillDataParser.parse(bytes)
                var parts = [String(format: "flags=0x%04X", p.flags)]
                if let v = p.instantaneousSpeedKmh { parts.append("speed=\(v)km/h") }
                if let v = p.averageSpeedKmh { parts.append("avgSpeed=\(v)km/h") }
                if let v = p.totalDistanceMeters { parts.append("distance=\(v)m") }
                if let v = p.inclinationPercent { parts.append("incline=\(v)%") }
                if let v = p.rampAngleDegrees { parts.append("ramp=\(v)deg") }
                if let v = p.positiveElevationGainMeters { parts.append("elev+=\(v)m") }
                if let v = p.elapsedTimeSeconds { parts.append("elapsed=\(v)s") }
                if let v = p.remainingTimeSeconds { parts.append("remaining=\(v)s") }
                if let v = p.heartRateBpm { parts.append("hr=\(v)") }
                if let v = p.totalEnergyKcal { parts.append("kcal=\(v)") }
                if p.moreData { parts.append("moreData") }
                if p.unknownFlags != 0 { parts.append(String(format: "unknownFlags=0x%04X", p.unknownFlags)) }
                if p.trailingByteCount > 0 { parts.append("trailingBytes=\(p.trailingByteCount)") }
                if let g = p.truncatedGroup { parts.append("TRUNCATED at \(g) (\(bytes.count) bytes)") }
                return parts.joined(separator: " ")
            case GATTUUID.fitnessMachineFeature:
                let f = try FitnessMachineFeatures.parse(bytes)
                return "features: \(f.supportedMachineFeatures.joined(separator: ", ")); targets: \(f.supportedTargetSettings.joined(separator: ", "))"
            case GATTUUID.supportedSpeedRange:
                let r = try SupportedRange.parseSpeed(bytes)
                return "speed \(r.minimum)-\(r.maximum) km/h step \(r.increment)"
            case GATTUUID.supportedInclinationRange:
                let r = try SupportedRange.parseInclination(bytes)
                return "incline \(r.minimum)-\(r.maximum) % step \(r.increment)"
            case GATTUUID.fitnessMachineStatus:
                return try FitnessMachineStatus.parse(bytes).summary
            case GATTUUID.trainingStatus:
                let s = try TrainingStatus.parse(bytes)
                return "training status: \(s.name)" + (s.text.map { " (\($0))" } ?? "")
            case GATTUUID.manufacturerName, GATTUUID.modelNumber, GATTUUID.serialNumber,
                 GATTUUID.hardwareRevision, GATTUUID.firmwareRevision, GATTUUID.softwareRevision, "2A00":
                return "\"" + String(decoding: bytes, as: UTF8.self) + "\""
            default:
                return nil
            }
        } catch {
            return "DECODE ERROR: \(error)"
        }
    }
}

/// Privacy for exports that may be shared publicly.
public enum DiagnosticPrivacy {
    /// Replaces scan-log messages about devices that are not part of the export
    /// (neighbours' phones, lights, medical devices…). Messages mention a device's
    /// identifier, so any "discovered …" message without an exported ID is redacted.
    public static func redactScanEvents(_ events: [DiagnosticEvent], keepingDeviceIDs ids: Set<String>) -> [DiagnosticEvent] {
        events.map { event in
            guard event.kind == .scan, let message = event.message, message.hasPrefix("discovered "),
                  !ids.contains(where: { message.contains($0) }) else { return event }
            var redacted = event
            redacted.message = "discovered a non-FTMS device (details omitted from export)"
            return redacted
        }
    }
}

public enum DiagnosticExporter {
    public static func json(_ export: DiagnosticExport) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .custom { date, enc in
            var c = enc.singleValueContainer()
            try c.encode(isoFormatter.string(from: date))
        }
        return try encoder.encode(export)
    }

    public static func decodeJSON(_ data: Data) throws -> DiagnosticExport {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { dec in
            let s = try dec.singleValueContainer().decode(String.self)
            guard let d = isoFormatter.date(from: s) else {
                throw DecodingError.dataCorrupted(.init(codingPath: dec.codingPath, debugDescription: "bad date \(s)"))
            }
            return d
        }
        return try decoder.decode(DiagnosticExport.self, from: data)
    }

    /// Packet log as CSV: one row per event, RFC 4180 quoting.
    public static func csv(_ events: [DiagnosticEvent]) -> String {
        var rows = ["id,timestamp,kind,characteristic,characteristic_name,hex,decoded,message"]
        for e in events {
            let fields = [String(e.id), isoFormatter.string(from: e.timestamp), e.kind.rawValue,
                          e.characteristic ?? "", e.characteristic.flatMap(GATTUUID.name(for:)) ?? "",
                          e.hex ?? "", e.decoded ?? "", e.message ?? ""]
            rows.append(fields.map(quote).joined(separator: ","))
        }
        return rows.joined(separator: "\n") + "\n"
    }

    private static func quote(_ s: String) -> String {
        if s.contains(",") || s.contains("\"") || s.contains("\n") {
            return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return s
    }

    // ISO 8601 with milliseconds; DateFormatter (not ISO8601DateFormatter) for Linux parity.
    static let isoFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSS'Z'"
        return f
    }()
}
