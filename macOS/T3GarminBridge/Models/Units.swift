import Foundation

public enum SpeedUnit: String, Codable, CaseIterable, Sendable { case kmh, mph }
public enum DistanceUnit: String, Codable, CaseIterable, Sendable { case kilometers, miles }

public enum UnitConversion {
    public static let metersPerMile = 1609.344
    public static let kmPerMile = 1.609344

    /// Below this speed pace is undefined (belt stopped or creeping).
    public static let minimumSpeedForPaceKmh = 1.0

    public static func kmhToMph(_ kmh: Double) -> Double { kmh / kmPerMile }
    public static func mphToKmh(_ mph: Double) -> Double { mph * kmPerMile }

    /// Pace in seconds per km, or nil when the belt is (nearly) stopped.
    public static func paceSecondsPerKm(speedKmh: Double) -> Double? {
        guard speedKmh.isFinite, speedKmh >= minimumSpeedForPaceKmh else { return nil }
        return 3600.0 / speedKmh
    }

    public static func paceSecondsPerMile(speedKmh: Double) -> Double? {
        paceSecondsPerKm(speedKmh: speedKmh).map { $0 * kmPerMile }
    }

    public static func metersToKilometers(_ m: Double) -> Double { m / 1000 }
    public static func metersToMiles(_ m: Double) -> Double { m / metersPerMile }
}

public enum MetricFormat {
    /// 330 -> "5:30". Rounds to the nearest second; nil -> "--:--".
    public static func pace(_ seconds: Double?) -> String {
        guard let s = seconds, s.isFinite, s > 0, s < 100 * 60 else { return "--:--" }
        let total = Int(s.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    /// 3725 -> "1:02:05", 125 -> "2:05".
    public static func duration(_ seconds: Int?) -> String {
        guard let s = seconds, s >= 0 else { return "--:--" }
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }

    public static func decimal(_ value: Double?, places: Int = 1) -> String {
        guard let v = value, v.isFinite else { return "--" }
        return String(format: "%.\(places)f", v)
    }
}
