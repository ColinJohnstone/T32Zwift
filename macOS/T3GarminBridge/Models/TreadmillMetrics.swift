import Foundation

/// Where a displayed value came from. Distinguishes what the treadmill
/// reported from what this software derived.
public enum MetricSource: String, Codable, Sendable {
    /// Reported by the treadmill in a GATT notification.
    case measured
    /// Derived by this software (e.g. pace from speed, distance by integration).
    case calculated
}

public struct Metric<Value: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
    public var value: Value
    public var source: MetricSource

    public init(_ value: Value, _ source: MetricSource) {
        self.value = value
        self.source = source
    }

    public static func measured(_ v: Value) -> Metric { Metric(v, .measured) }
    public static func calculated(_ v: Value) -> Metric { Metric(v, .calculated) }
}

/// Shared conceptual data model. The Garmin app mirrors these field names
/// (see Garmin/T3GarminBridge/source/TreadmillMetrics.mc).
///
/// A nil metric means "not available": the treadmill does not report it and
/// it cannot be derived honestly. Views must show a placeholder, never 0.
public struct TreadmillMetrics: Codable, Equatable, Sendable {
    public var instantaneousSpeedKmh: Metric<Double>?
    public var averageSpeedKmh: Metric<Double>?
    public var paceSecondsPerKm: Metric<Double>?
    public var totalDistanceMeters: Metric<Double>?
    public var inclinePercent: Metric<Double>?
    public var elevationGainMeters: Metric<Double>?
    public var elapsedTimeSeconds: Metric<Int>?
    public var remainingTimeSeconds: Metric<Int>?
    public var heartRateBpm: Metric<Int>?
    public var connectionState: ConnectionState
    /// Time the last valid treadmill packet was received.
    public var lastUpdatedTimestamp: Date?
    /// True when no packet has arrived within the staleness window. Views must
    /// visibly mark stale values (they are not current).
    public var isStale: Bool

    public init(connectionState: ConnectionState = .idle) {
        self.connectionState = connectionState
        self.isStale = true
    }

    public static let empty = TreadmillMetrics()
}
