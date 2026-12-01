// Running Speed and Cadence (RSC) service 0x1814 — the standard Bluetooth
// "foot pod" profile that Garmin watches pair as a sensor.
//
// The Mac uses this to re-broadcast treadmill speed and distance to the watch
// (FootPodBridge). Encoding only; the bridge never reads RSC from anywhere.
//
// RSC Measurement (0x2A53):
// | Field                        | Type   | Unit / resolution |
// |------------------------------|--------|-------------------|
// | Flags                        | uint8  | bit0 stride length present, bit1 total distance present, bit2 running (1) / walking (0) |
// | Instantaneous Speed          | uint16 | 1/256 m/s         |
// | Instantaneous Cadence        | uint8  | steps per minute  |
// | Instantaneous Stride Length  | uint16 | 1/100 m (only if bit0) |
// | Total Distance               | uint32 | 1/10 m (only if bit1)  |

public enum RunningSpeedCadence {
    public static let serviceUUID = "1814"
    public static let measurementUUID = "2A53"
    public static let featureUUID = "2A54"
    public static let sensorLocationUUID = "2A5D"

    /// RSC Feature: total distance supported (bit1) + walking/running status supported (bit2).
    public static let featureValue: [UInt8] = [0x06, 0x00]
    /// Sensor Location: 2 = "In shoe".
    public static let sensorLocationValue: [UInt8] = [0x02]

    /// Speeds at or above this are flagged "running" (the treadmill does not say; this is a label only).
    public static let runningThresholdKmh = 8.0

    /// Encodes one RSC Measurement.
    /// - Parameters:
    ///   - speedKmh: treadmill belt speed.
    ///   - totalDistanceMeters: treadmill (or calculated) distance; omitted when nil.
    ///   - cadence: steps/min. The treadmill does not measure cadence, so callers send 0.
    public static func encodeMeasurement(speedKmh: Double, totalDistanceMeters: Double?, cadence: UInt8 = 0) -> [UInt8] {
        var flags: UInt8 = 0
        if totalDistanceMeters != nil { flags |= 0x02 }
        if speedKmh >= runningThresholdKmh { flags |= 0x04 }

        let speedRaw = UInt16(clamping: Int((max(speedKmh, 0) / 3.6 * 256).rounded()))
        var w = ByteWriter()
        w.uint8(flags)
        w.uint16(speedRaw)
        w.uint8(cadence)
        var bytes = w.bytes
        if let d = totalDistanceMeters {
            let raw = UInt32(clamping: Int((max(d, 0) * 10).rounded(.down)))
            bytes += [UInt8(raw & 0xFF), UInt8((raw >> 8) & 0xFF), UInt8((raw >> 16) & 0xFF), UInt8(raw >> 24)]
        }
        return bytes
    }

    /// Decodes an RSC Measurement (tests and diagnostics).
    public static func decodeMeasurement(_ bytes: [UInt8]) throws -> (speedKmh: Double, cadence: Int, totalDistanceMeters: Double?, running: Bool) {
        guard !bytes.isEmpty else { throw FTMSParseError.empty }
        var r = ByteReader(bytes)
        let flags = try r.uint8("flags")
        let speed = Double(try r.uint16("instantaneousSpeed")) / 256 * 3.6
        let cadence = Int(try r.uint8("instantaneousCadence"))
        if flags & 0x01 != 0 { _ = try r.uint16("instantaneousStrideLength") }
        var distance: Double?
        if flags & 0x02 != 0 { distance = Double(try r.uint32("totalDistance")) / 10 }
        return (speed, cadence, distance, flags & 0x04 != 0)
    }
}
