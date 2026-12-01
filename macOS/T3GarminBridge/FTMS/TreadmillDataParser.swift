// Treadmill Data characteristic (0x2ACD) decoder.
// Reference: Bluetooth SIG, Fitness Machine Service 1.0, section 4.9.
//
// Packet = Flags (uint16) followed by the fields whose flag bit is set, in the
// order of the bits below. Bit 0 is INVERTED: Instantaneous Speed is present
// when bit 0 ("More Data") is 0.
//
// | Bit | Field(s)                                   | Type          | Unit / resolution |
// |-----|--------------------------------------------|---------------|-------------------|
// |  0  | Instantaneous Speed (present when bit = 0) | uint16        | 0.01 km/h         |
// |  1  | Average Speed                              | uint16        | 0.01 km/h         |
// |  2  | Total Distance                             | uint24        | 1 m               |
// |  3  | Inclination, Ramp Angle Setting            | sint16,sint16 | 0.1 %, 0.1 deg    |
// |  4  | Positive, Negative Elevation Gain          | uint16,uint16 | 0.1 m             |
// |  5  | Instantaneous Pace                         | uint8         | 0.1 km/min        |
// |  6  | Average Pace                               | uint8         | 0.1 km/min        |
// |  7  | Total Energy, Energy/Hour, Energy/Minute   | u16,u16,u8    | kcal              |
// |  8  | Heart Rate                                 | uint8         | bpm               |
// |  9  | Metabolic Equivalent                       | uint8         | 0.1               |
// | 10  | Elapsed Time                               | uint16        | 1 s               |
// | 11  | Remaining Time                             | uint16        | 1 s               |
// | 12  | Force on Belt, Power Output                | sint16,sint16 | N, W              |
// |13-15| Reserved for future use                    |               |                   |
//
// "Data not available" sentinels: 0x7FFF for the sint16 inclination / ramp
// angle and force / power, 0xFFFF / 0xFF for the energy fields. These decode to nil.
//
// Truncation: complete leading field groups are kept; the first incomplete
// group is reported in `truncatedGroup` and never decoded.

public struct TreadmillDataFlags: OptionSet, Sendable, Codable, Hashable {
    public let rawValue: UInt16
    public init(rawValue: UInt16) { self.rawValue = rawValue }

    public static let moreData            = TreadmillDataFlags(rawValue: 1 << 0)
    public static let averageSpeed        = TreadmillDataFlags(rawValue: 1 << 1)
    public static let totalDistance       = TreadmillDataFlags(rawValue: 1 << 2)
    public static let inclination         = TreadmillDataFlags(rawValue: 1 << 3)
    public static let elevationGain       = TreadmillDataFlags(rawValue: 1 << 4)
    public static let instantaneousPace   = TreadmillDataFlags(rawValue: 1 << 5)
    public static let averagePace         = TreadmillDataFlags(rawValue: 1 << 6)
    public static let expendedEnergy      = TreadmillDataFlags(rawValue: 1 << 7)
    public static let heartRate           = TreadmillDataFlags(rawValue: 1 << 8)
    public static let metabolicEquivalent = TreadmillDataFlags(rawValue: 1 << 9)
    public static let elapsedTime         = TreadmillDataFlags(rawValue: 1 << 10)
    public static let remainingTime       = TreadmillDataFlags(rawValue: 1 << 11)
    public static let forceAndPower       = TreadmillDataFlags(rawValue: 1 << 12)

    public static let knownMask: UInt16 = 0x1FFF
}

/// One decoded Treadmill Data notification. Every optional field is nil when
/// its flag bit was not set or the server sent the "not available" sentinel.
public struct TreadmillDataPacket: Equatable, Sendable, Codable {
    public var flags: UInt16
    public var instantaneousSpeedKmh: Double?
    public var averageSpeedKmh: Double?
    public var totalDistanceMeters: UInt32?
    public var inclinationPercent: Double?
    public var rampAngleDegrees: Double?
    public var positiveElevationGainMeters: Double?
    public var negativeElevationGainMeters: Double?
    public var instantaneousPaceKmPerMin: Double?
    public var averagePaceKmPerMin: Double?
    public var totalEnergyKcal: Int?
    public var energyPerHourKcal: Int?
    public var energyPerMinuteKcal: Int?
    public var heartRateBpm: Int?
    public var metabolicEquivalent: Double?
    public var elapsedTimeSeconds: Int?
    public var remainingTimeSeconds: Int?
    public var forceOnBeltNewtons: Int?
    public var powerOutputWatts: Int?
    /// Flag bits 13-15 (reserved). Their fields cannot be decoded, but since
    /// reserved bits follow every known bit, the known fields remain valid.
    public var unknownFlags: UInt16
    /// Bytes left over after all flagged fields were read (for a truncated
    /// packet: the bytes of the incomplete group).
    public var trailingByteCount: Int
    /// Name of the first flagged field group that did not fit, or nil when the
    /// packet was complete. Seen when a central with the default 23-byte ATT
    /// MTU receives a longer notification cut to 20 bytes. Groups before it
    /// are complete and valid because FTMS fields have a fixed order.
    public var truncatedGroup: String?

    public init(flags: UInt16 = 0) {
        self.flags = flags
        self.unknownFlags = flags & ~TreadmillDataFlags.knownMask
        self.trailingByteCount = 0
    }

    public var moreData: Bool { flags & TreadmillDataFlags.moreData.rawValue != 0 }

    /// True when at least one data field was decoded.
    public var hasAnyDataField: Bool {
        instantaneousSpeedKmh != nil || averageSpeedKmh != nil || totalDistanceMeters != nil
            || inclinationPercent != nil || rampAngleDegrees != nil || positiveElevationGainMeters != nil
            || negativeElevationGainMeters != nil || instantaneousPaceKmPerMin != nil || averagePaceKmPerMin != nil
            || totalEnergyKcal != nil || energyPerHourKcal != nil || energyPerMinuteKcal != nil
            || heartRateBpm != nil || metabolicEquivalent != nil || elapsedTimeSeconds != nil
            || remainingTimeSeconds != nil || forceOnBeltNewtons != nil || powerOutputWatts != nil
    }
}

public enum TreadmillDataParser {
    /// Decodes one notification.
    ///
    /// Every flagged field group that is completely present is returned. If
    /// the packet ends inside a group, decoding stops there and
    /// `truncatedGroup` names it; the incomplete group is never decoded.
    /// Throws only for an empty packet or incomplete flags.
    public static func parse(_ bytes: [UInt8]) throws -> TreadmillDataPacket {
        guard !bytes.isEmpty else { throw FTMSParseError.empty }
        var r = ByteReader(bytes)
        let rawFlags = try r.uint16("flags")
        var p = TreadmillDataPacket(flags: rawFlags)
        do {
            try decodeGroups(TreadmillDataFlags(rawValue: rawFlags), &r, &p)
        } catch let FTMSParseError.truncated(group, _, _, _) {
            p.truncatedGroup = group
        }
        p.trailingByteCount = r.remaining
        return p
    }

    /// Group names (used in `truncatedGroup`) are shared with the Python and Monkey C decoders.
    private static func decodeGroups(_ flags: TreadmillDataFlags, _ r: inout ByteReader, _ p: inout TreadmillDataPacket) throws {
        if !flags.contains(.moreData) {
            try r.ensure(2, "instantaneousSpeed")
            p.instantaneousSpeedKmh = Double(try r.uint16("instantaneousSpeed")) / 100.0
        }
        if flags.contains(.averageSpeed) {
            try r.ensure(2, "averageSpeed")
            p.averageSpeedKmh = Double(try r.uint16("averageSpeed")) / 100.0
        }
        if flags.contains(.totalDistance) {
            try r.ensure(3, "totalDistance")
            p.totalDistanceMeters = try r.uint24("totalDistance")
        }
        if flags.contains(.inclination) {
            try r.ensure(4, "inclination")
            let incline = try r.int16("inclination")
            let ramp = try r.int16("rampAngleSetting")
            p.inclinationPercent = incline == Int16.max ? nil : Double(incline) / 10.0
            p.rampAngleDegrees = ramp == Int16.max ? nil : Double(ramp) / 10.0
        }
        if flags.contains(.elevationGain) {
            try r.ensure(4, "elevationGain")
            p.positiveElevationGainMeters = Double(try r.uint16("positiveElevationGain")) / 10.0
            p.negativeElevationGainMeters = Double(try r.uint16("negativeElevationGain")) / 10.0
        }
        if flags.contains(.instantaneousPace) {
            try r.ensure(1, "instantaneousPace")
            p.instantaneousPaceKmPerMin = Double(try r.uint8("instantaneousPace")) / 10.0
        }
        if flags.contains(.averagePace) {
            try r.ensure(1, "averagePace")
            p.averagePaceKmPerMin = Double(try r.uint8("averagePace")) / 10.0
        }
        if flags.contains(.expendedEnergy) {
            try r.ensure(5, "expendedEnergy")
            let total = try r.uint16("totalEnergy")
            let perHour = try r.uint16("energyPerHour")
            let perMinute = try r.uint8("energyPerMinute")
            p.totalEnergyKcal = total == 0xFFFF ? nil : Int(total)
            p.energyPerHourKcal = perHour == 0xFFFF ? nil : Int(perHour)
            p.energyPerMinuteKcal = perMinute == 0xFF ? nil : Int(perMinute)
        }
        if flags.contains(.heartRate) {
            try r.ensure(1, "heartRate")
            p.heartRateBpm = Int(try r.uint8("heartRate"))
        }
        if flags.contains(.metabolicEquivalent) {
            try r.ensure(1, "metabolicEquivalent")
            p.metabolicEquivalent = Double(try r.uint8("metabolicEquivalent")) / 10.0
        }
        if flags.contains(.elapsedTime) {
            try r.ensure(2, "elapsedTime")
            p.elapsedTimeSeconds = Int(try r.uint16("elapsedTime"))
        }
        if flags.contains(.remainingTime) {
            try r.ensure(2, "remainingTime")
            p.remainingTimeSeconds = Int(try r.uint16("remainingTime"))
        }
        if flags.contains(.forceAndPower) {
            try r.ensure(4, "forceAndPower")
            // 0x7FFF = not available (sent by the Life Fitness T3 for Force on Belt).
            let force = try r.int16("forceOnBelt")
            let power = try r.int16("powerOutput")
            p.forceOnBeltNewtons = force == Int16.max ? nil : Int(force)
            p.powerOutputWatts = power == Int16.max ? nil : Int(power)
        }
    }
}

/// Encoder for the simulator and mock peripheral ONLY.
public enum TreadmillDataEncoder {
    public static func encode(_ p: TreadmillDataPacket) -> [UInt8] {
        var f: UInt16 = 0
        if p.instantaneousSpeedKmh == nil { f |= TreadmillDataFlags.moreData.rawValue }
        if p.averageSpeedKmh != nil { f |= TreadmillDataFlags.averageSpeed.rawValue }
        if p.totalDistanceMeters != nil { f |= TreadmillDataFlags.totalDistance.rawValue }
        if p.inclinationPercent != nil || p.rampAngleDegrees != nil { f |= TreadmillDataFlags.inclination.rawValue }
        if p.positiveElevationGainMeters != nil || p.negativeElevationGainMeters != nil { f |= TreadmillDataFlags.elevationGain.rawValue }
        if p.instantaneousPaceKmPerMin != nil { f |= TreadmillDataFlags.instantaneousPace.rawValue }
        if p.averagePaceKmPerMin != nil { f |= TreadmillDataFlags.averagePace.rawValue }
        if p.totalEnergyKcal != nil || p.energyPerHourKcal != nil || p.energyPerMinuteKcal != nil { f |= TreadmillDataFlags.expendedEnergy.rawValue }
        if p.heartRateBpm != nil { f |= TreadmillDataFlags.heartRate.rawValue }
        if p.metabolicEquivalent != nil { f |= TreadmillDataFlags.metabolicEquivalent.rawValue }
        if p.elapsedTimeSeconds != nil { f |= TreadmillDataFlags.elapsedTime.rawValue }
        if p.remainingTimeSeconds != nil { f |= TreadmillDataFlags.remainingTime.rawValue }
        if p.forceOnBeltNewtons != nil || p.powerOutputWatts != nil { f |= TreadmillDataFlags.forceAndPower.rawValue }

        func u16(_ v: Double, _ scale: Double) -> UInt16 { UInt16(clamping: Int((v * scale).rounded())) }
        func s16(_ v: Double?, _ scale: Double) -> Int16 {
            guard let v else { return Int16.max }
            return Int16(clamping: Int((v * scale).rounded()))
        }

        var w = ByteWriter()
        w.uint16(f)
        if let v = p.instantaneousSpeedKmh { w.uint16(u16(v, 100)) }
        if let v = p.averageSpeedKmh { w.uint16(u16(v, 100)) }
        if let v = p.totalDistanceMeters { w.uint24(min(v, 0xFFFFFF)) }
        if f & TreadmillDataFlags.inclination.rawValue != 0 {
            w.int16(s16(p.inclinationPercent, 10)); w.int16(s16(p.rampAngleDegrees, 10))
        }
        if f & TreadmillDataFlags.elevationGain.rawValue != 0 {
            w.uint16(u16(p.positiveElevationGainMeters ?? 0, 10)); w.uint16(u16(p.negativeElevationGainMeters ?? 0, 10))
        }
        if let v = p.instantaneousPaceKmPerMin { w.uint8(UInt8(clamping: Int((v * 10).rounded()))) }
        if let v = p.averagePaceKmPerMin { w.uint8(UInt8(clamping: Int((v * 10).rounded()))) }
        if f & TreadmillDataFlags.expendedEnergy.rawValue != 0 {
            w.uint16(p.totalEnergyKcal.map { UInt16(clamping: $0) } ?? 0xFFFF)
            w.uint16(p.energyPerHourKcal.map { UInt16(clamping: $0) } ?? 0xFFFF)
            w.uint8(p.energyPerMinuteKcal.map { UInt8(clamping: $0) } ?? 0xFF)
        }
        if let v = p.heartRateBpm { w.uint8(UInt8(clamping: v)) }
        if let v = p.metabolicEquivalent { w.uint8(UInt8(clamping: Int((v * 10).rounded()))) }
        if let v = p.elapsedTimeSeconds { w.uint16(UInt16(clamping: v)) }
        if let v = p.remainingTimeSeconds { w.uint16(UInt16(clamping: v)) }
        if f & TreadmillDataFlags.forceAndPower.rawValue != 0 {
            w.int16(p.forceOnBeltNewtons.map { Int16(clamping: $0) } ?? Int16.max)
            w.int16(p.powerOutputWatts.map { Int16(clamping: $0) } ?? Int16.max)
        }
        return w.bytes
    }

    /// Splits a record across notifications of at most `maxLength` bytes, the
    /// way servers with the default 23-byte ATT MTU (20-byte payload) must.
    /// Earlier fragments carry More Data = 1; the final fragment carries the
    /// instantaneous speed with More Data = 0.
    public static func encodeFragmented(_ p: TreadmillDataPacket, maxLength: Int = 20) -> [[UInt8]] {
        let whole = encode(p)
        if whole.count <= maxLength { return [whole] }

        // Build each optional field group as its own tiny packet and pack greedily.
        var groups: [TreadmillDataPacket] = []
        func add(_ mutate: (inout TreadmillDataPacket) -> Void) {
            var g = TreadmillDataPacket(); mutate(&g)
            groups.append(g)
        }
        if p.averageSpeedKmh != nil { add { $0.averageSpeedKmh = p.averageSpeedKmh } }
        if p.totalDistanceMeters != nil { add { $0.totalDistanceMeters = p.totalDistanceMeters } }
        if p.inclinationPercent != nil || p.rampAngleDegrees != nil {
            add { $0.inclinationPercent = p.inclinationPercent; $0.rampAngleDegrees = p.rampAngleDegrees }
        }
        if p.positiveElevationGainMeters != nil || p.negativeElevationGainMeters != nil {
            add { $0.positiveElevationGainMeters = p.positiveElevationGainMeters; $0.negativeElevationGainMeters = p.negativeElevationGainMeters }
        }
        if p.instantaneousPaceKmPerMin != nil { add { $0.instantaneousPaceKmPerMin = p.instantaneousPaceKmPerMin } }
        if p.averagePaceKmPerMin != nil { add { $0.averagePaceKmPerMin = p.averagePaceKmPerMin } }
        if p.totalEnergyKcal != nil || p.energyPerHourKcal != nil || p.energyPerMinuteKcal != nil {
            add { $0.totalEnergyKcal = p.totalEnergyKcal; $0.energyPerHourKcal = p.energyPerHourKcal; $0.energyPerMinuteKcal = p.energyPerMinuteKcal }
        }
        if p.heartRateBpm != nil { add { $0.heartRateBpm = p.heartRateBpm } }
        if p.metabolicEquivalent != nil { add { $0.metabolicEquivalent = p.metabolicEquivalent } }
        if p.elapsedTimeSeconds != nil { add { $0.elapsedTimeSeconds = p.elapsedTimeSeconds } }
        if p.remainingTimeSeconds != nil { add { $0.remainingTimeSeconds = p.remainingTimeSeconds } }
        if p.forceOnBeltNewtons != nil || p.powerOutputWatts != nil {
            add { $0.forceOnBeltNewtons = p.forceOnBeltNewtons; $0.powerOutputWatts = p.powerOutputWatts }
        }

        func merge(_ a: TreadmillDataPacket, _ b: TreadmillDataPacket) -> TreadmillDataPacket {
            var m = a
            m.averageSpeedKmh = m.averageSpeedKmh ?? b.averageSpeedKmh
            m.totalDistanceMeters = m.totalDistanceMeters ?? b.totalDistanceMeters
            m.inclinationPercent = m.inclinationPercent ?? b.inclinationPercent
            m.rampAngleDegrees = m.rampAngleDegrees ?? b.rampAngleDegrees
            m.positiveElevationGainMeters = m.positiveElevationGainMeters ?? b.positiveElevationGainMeters
            m.negativeElevationGainMeters = m.negativeElevationGainMeters ?? b.negativeElevationGainMeters
            m.instantaneousPaceKmPerMin = m.instantaneousPaceKmPerMin ?? b.instantaneousPaceKmPerMin
            m.averagePaceKmPerMin = m.averagePaceKmPerMin ?? b.averagePaceKmPerMin
            m.totalEnergyKcal = m.totalEnergyKcal ?? b.totalEnergyKcal
            m.energyPerHourKcal = m.energyPerHourKcal ?? b.energyPerHourKcal
            m.energyPerMinuteKcal = m.energyPerMinuteKcal ?? b.energyPerMinuteKcal
            m.heartRateBpm = m.heartRateBpm ?? b.heartRateBpm
            m.metabolicEquivalent = m.metabolicEquivalent ?? b.metabolicEquivalent
            m.elapsedTimeSeconds = m.elapsedTimeSeconds ?? b.elapsedTimeSeconds
            m.remainingTimeSeconds = m.remainingTimeSeconds ?? b.remainingTimeSeconds
            m.forceOnBeltNewtons = m.forceOnBeltNewtons ?? b.forceOnBeltNewtons
            m.powerOutputWatts = m.powerOutputWatts ?? b.powerOutputWatts
            return m
        }

        // Final fragment starts with speed; pack trailing groups into it first,
        // working backwards, then fill earlier fragments.
        var fragments: [TreadmillDataPacket] = []
        var current = TreadmillDataPacket(); current.instantaneousSpeedKmh = p.instantaneousSpeedKmh
        var pending = groups
        while let g = pending.popLast() {
            let candidate = merge(current, g)
            if encode(candidate).count <= maxLength {
                current = candidate
            } else {
                fragments.insert(current, at: 0)
                current = g
            }
        }
        fragments.insert(current, at: 0)
        return fragments.map(encode)
    }
}
