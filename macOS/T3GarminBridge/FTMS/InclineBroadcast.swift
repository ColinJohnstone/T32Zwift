// Private "T3 Incline" channel the Mac relay exposes for the Garmin
// Connect IQ data field (Garmin/T3InclineField). Garmin's native Treadmill
// activity cannot take incline from a sensor, so the data field reads it here.
//
// Service        85110001-3999-46CE-B6D2-42300F978F06
// Characteristic 85110002-3999-46CE-B6D2-42300F978F06 (notify), 5 bytes:
// | Byte | Field        | Type   | Unit               |
// |------|--------------|--------|--------------------|
// | 0    | Flags        | uint8  | bit0 incline valid, bit1 speed valid |
// | 1-2  | Incline      | sint16 | 0.1 %  (LE)        |
// | 3-4  | Speed        | uint16 | 0.01 km/h (LE)     |
//
// Mirrored in Garmin/T3InclineField/source/InclineLink.mc (parseIncline).

public enum InclineBroadcast {
    public static let serviceUUID = "85110001-3999-46CE-B6D2-42300F978F06"
    public static let characteristicUUID = "85110002-3999-46CE-B6D2-42300F978F06"

    public static func encode(inclinePercent: Double?, speedKmh: Double?) -> [UInt8] {
        var flags: UInt8 = 0
        if inclinePercent != nil { flags |= 0x01 }
        if speedKmh != nil { flags |= 0x02 }
        var w = ByteWriter()
        w.uint8(flags)
        w.int16(Int16(clamping: Int(((inclinePercent ?? 0) * 10).rounded())))
        w.uint16(UInt16(clamping: Int(((speedKmh ?? 0) * 100).rounded())))
        return w.bytes
    }

    public static func decode(_ bytes: [UInt8]) throws -> (inclinePercent: Double?, speedKmh: Double?) {
        guard !bytes.isEmpty else { throw FTMSParseError.empty }
        var r = ByteReader(bytes)
        let flags = try r.uint8("flags")
        let incline = Double(try r.int16("incline")) / 10
        let speed = Double(try r.uint16("speed")) / 100
        return (flags & 0x01 != 0 ? incline : nil, flags & 0x02 != 0 ? speed : nil)
    }
}
