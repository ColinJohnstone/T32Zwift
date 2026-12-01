import Foundation

public struct MetricsEngineConfiguration: Sendable {
    /// No packet for this long => values are stale. FTMS treadmills notify ~1 Hz.
    public var staleAfterSeconds: Double = 3.0
    /// Speed samples further apart than this are not integrated (gap / dropout).
    public var maxIntegrationGapSeconds: Double = 5.0
    /// Reported distance dropping by more than this means the treadmill started a new workout.
    public var distanceResetThresholdMeters: Double = 10
    /// If the treadmill's reported distance has not increased at all while
    /// integrated speed exceeds this, the reported value is treated as broken
    /// and the calculated distance is shown instead. 250 m tolerates consoles
    /// that update in coarse steps (0.01 mi = 16 m, 0.1 km, 0.1 mi = 161 m).
    public var stuckDistanceThresholdMeters: Double = 250
    /// Plausibility limits; out-of-range fields are dropped and counted.
    public var maximumPlausibleSpeedKmh: Double = 40
    public var plausibleInclineRange: ClosedRange<Double> = -15 ... 40

    public init() {}
}

public enum MetricsEvent: Equatable, Sendable {
    case packetRejected(String)
    /// Packet ended inside the named field group; complete groups were used.
    case packetTruncated(String)
    case implausibleField(String)
    case sessionReset
    /// The treadmill's distance never moved; showing calculated distance instead.
    case reportedDistanceIgnored(String)
}

public struct MetricsStatistics: Equatable, Sendable, Codable {
    public var packetsAccepted = 0
    public var packetsRejected = 0
    public var packetsTruncated = 0
    public var implausibleFields = 0
    public var sessionResets = 0

    /// Explicitly public: the synthesized memberwise init is internal, which
    /// left only `init(from:)` visible to the app module.
    public init() {}
}

/// Turns a stream of decoded Treadmill Data packets into display metrics.
///
/// Rules:
///  * Latest value wins per field. FTMS servers may spread one record over
///    several notifications ("More Data" bit), so every field is applied as it
///    arrives instead of waiting for a complete record.
///  * Truncated packets are used for their complete leading fields.
///  * Treadmill-reported distance is preferred. Speed is always integrated as
///    well; the calculated value is shown (marked `.calculated`) when the
///    treadmill never reports distance, or when its distance never moves.
///  * Pace is always `.calculated` from instantaneous speed.
///  * Incline is shown only when the treadmill reports it.
///  * A reported average speed of 0 is ignored (the T3 sends 0); average speed
///    is then calculated from distance and elapsed time.
///  * `snapshot(at:)` marks the metrics stale when packets stop arriving.
public struct MetricsEngine: Sendable {
    public let configuration: MetricsEngineConfiguration
    public private(set) var statistics = MetricsStatistics()
    /// Distance from integrating instantaneous speed (always maintained; diagnostics).
    public private(set) var integratedDistanceMeters = 0.0
    public private(set) var reportedDistanceIgnored = false

    private var metrics = TreadmillMetrics()
    private var lastSpeedSample: (time: Date, kmh: Double)?
    private var lastReportedDistance: Double?
    private var reportedDistanceAtSessionStart: Double?
    private var reportedDistanceHasIncreased = false
    private var hasReportedElapsed = false
    private var movingStartedAt: Date?

    public init(configuration: MetricsEngineConfiguration = MetricsEngineConfiguration()) {
        self.configuration = configuration
    }

    public mutating func reset() {
        self = MetricsEngine(configuration: configuration)
    }

    /// Decode and ingest one raw Treadmill Data notification.
    @discardableResult
    public mutating func ingest(raw bytes: [UInt8], at time: Date) -> [MetricsEvent] {
        let packet: TreadmillDataPacket
        do {
            packet = try TreadmillDataParser.parse(bytes)
        } catch {
            statistics.packetsRejected += 1
            return [.packetRejected(String(describing: error))]
        }
        guard let group = packet.truncatedGroup else { return ingest(packet, at: time) }
        guard packet.hasAnyDataField else {
            statistics.packetsRejected += 1
            return [.packetRejected("truncated before any field (\(group), \(bytes.count) bytes)")]
        }
        statistics.packetsTruncated += 1
        return [.packetTruncated(group)] + ingest(packet, at: time)
    }

    @discardableResult
    public mutating func ingest(_ packet: TreadmillDataPacket, at time: Date) -> [MetricsEvent] {
        var events: [MetricsEvent] = []
        statistics.packetsAccepted += 1

        // Session reset detection must happen before distance is applied.
        if let d = packet.totalDistanceMeters.map(Double.init),
           let last = lastReportedDistance,
           last - d > configuration.distanceResetThresholdMeters {
            startNewSession()
            statistics.sessionResets += 1
            events.append(.sessionReset)
        }

        if let speed = packet.instantaneousSpeedKmh {
            if speed < 0 || speed > configuration.maximumPlausibleSpeedKmh {
                statistics.implausibleFields += 1
                events.append(.implausibleField("instantaneousSpeedKmh=\(speed)"))
            } else {
                applySpeed(speed, at: time)
            }
        }

        if let avg = packet.averageSpeedKmh, avg > 0, avg <= configuration.maximumPlausibleSpeedKmh {
            metrics.averageSpeedKmh = .measured(avg)
        }

        if let d = packet.totalDistanceMeters.map(Double.init) {
            if reportedDistanceAtSessionStart == nil { reportedDistanceAtSessionStart = d }
            if let start = reportedDistanceAtSessionStart, d > start { reportedDistanceHasIncreased = true }
            lastReportedDistance = d
        }
        events += updateDisplayedDistance()

        if let incline = packet.inclinationPercent {
            if configuration.plausibleInclineRange.contains(incline) {
                metrics.inclinePercent = .measured(incline)
            } else {
                statistics.implausibleFields += 1
                events.append(.implausibleField("inclinationPercent=\(incline)"))
            }
        }

        if let gain = packet.positiveElevationGainMeters {
            metrics.elevationGainMeters = .measured(gain)
        }

        if let e = packet.elapsedTimeSeconds {
            hasReportedElapsed = true
            metrics.elapsedTimeSeconds = .measured(e)
        } else if !hasReportedElapsed, let start = movingStartedAt {
            metrics.elapsedTimeSeconds = .calculated(Int(time.timeIntervalSince(start)))
        }

        if let r = packet.remainingTimeSeconds { metrics.remainingTimeSeconds = .measured(r) }
        if let hr = packet.heartRateBpm, hr > 0 { metrics.heartRateBpm = .measured(hr) }

        if metrics.averageSpeedKmh?.source != .measured,
           let dist = metrics.totalDistanceMeters?.value, dist > 0,
           let elapsed = metrics.elapsedTimeSeconds?.value, elapsed > 0 {
            metrics.averageSpeedKmh = .calculated(dist / Double(elapsed) * 3.6)
        }

        metrics.lastUpdatedTimestamp = time
        return events
    }

    private mutating func applySpeed(_ speed: Double, at time: Date) {
        metrics.instantaneousSpeedKmh = .measured(speed)
        metrics.paceSecondsPerKm = UnitConversion.paceSecondsPerKm(speedKmh: speed).map { .calculated($0) }

        if speed > 0, movingStartedAt == nil { movingStartedAt = time }

        if let prev = lastSpeedSample {
            let dt = time.timeIntervalSince(prev.time)
            if dt > 0, dt <= configuration.maxIntegrationGapSeconds {
                // Trapezoidal integration, km/h -> m/s.
                integratedDistanceMeters += (prev.kmh + speed) / 2 / 3.6 * dt
            }
        }
        lastSpeedSample = (time, speed)
    }

    private mutating func updateDisplayedDistance() -> [MetricsEvent] {
        var events: [MetricsEvent] = []
        if let reported = lastReportedDistance, !reportedDistanceIgnored {
            if !reportedDistanceHasIncreased, integratedDistanceMeters > configuration.stuckDistanceThresholdMeters {
                reportedDistanceIgnored = true
                events.append(.reportedDistanceIgnored(String(format: "treadmill distance stuck at %.0f m while speed integrates to %.0f m",
                                                              reported, integratedDistanceMeters)))
            } else {
                metrics.totalDistanceMeters = .measured(reported)
                return events
            }
        }
        if lastSpeedSample != nil {
            metrics.totalDistanceMeters = .calculated(integratedDistanceMeters)
        }
        return events
    }

    private mutating func startNewSession() {
        integratedDistanceMeters = 0
        lastSpeedSample = nil
        movingStartedAt = nil
        hasReportedElapsed = false
        lastReportedDistance = nil
        reportedDistanceAtSessionStart = nil
        reportedDistanceHasIncreased = false
        reportedDistanceIgnored = false
        let keepState = metrics.connectionState
        metrics = TreadmillMetrics(connectionState: keepState)
    }

    /// Metrics as they should be displayed at `now`.
    public func snapshot(at now: Date, connectionState: ConnectionState) -> TreadmillMetrics {
        var m = metrics
        m.connectionState = connectionState
        if let last = m.lastUpdatedTimestamp {
            m.isStale = now.timeIntervalSince(last) > configuration.staleAfterSeconds || !connectionState.isLive
        } else {
            m.isStale = true
        }
        return m
    }
}
