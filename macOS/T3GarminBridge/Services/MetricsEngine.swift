import Foundation

public struct MetricsEngineConfiguration: Sendable {
    /// No packet for this long => values are stale. FTMS treadmills notify ~1 Hz.
    public var staleAfterSeconds: Double = 3.0
    /// Speed samples further apart than this are not integrated (gap / dropout).
    public var maxIntegrationGapSeconds: Double = 5.0
    /// Reported distance dropping by more than this means the treadmill started a new workout.
    public var distanceResetThresholdMeters: Double = 10
    /// Plausibility limits; out-of-range fields are dropped and counted.
    public var maximumPlausibleSpeedKmh: Double = 40
    public var plausibleInclineRange: ClosedRange<Double> = -15 ... 40

    public init() {}
}

public enum MetricsEvent: Equatable, Sendable {
    case packetRejected(String)
    case implausibleField(String)
    case sessionReset
}

public struct MetricsStatistics: Equatable, Sendable, Codable {
    public var packetsAccepted = 0
    public var packetsRejected = 0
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
///  * Treadmill-reported distance is always preferred. Distance is integrated
///    from speed only if the treadmill has never reported distance this
///    session; the result is marked `.calculated`.
///  * Pace is always `.calculated` from instantaneous speed.
///  * Incline is shown only when the treadmill reports it.
///  * `snapshot(at:)` marks the metrics stale when packets stop arriving.
public struct MetricsEngine: Sendable {
    public let configuration: MetricsEngineConfiguration
    public private(set) var statistics = MetricsStatistics()

    private var metrics = TreadmillMetrics()
    private var lastSpeedSample: (time: Date, kmh: Double)?
    private var integratedDistanceMeters = 0.0
    private var hasReportedDistance = false
    private var lastReportedDistance: Double?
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
        do {
            return ingest(try TreadmillDataParser.parse(bytes), at: time)
        } catch {
            statistics.packetsRejected += 1
            return [.packetRejected(String(describing: error))]
        }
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

        if let avg = packet.averageSpeedKmh, avg <= configuration.maximumPlausibleSpeedKmh {
            metrics.averageSpeedKmh = .measured(avg)
        }

        if let d = packet.totalDistanceMeters {
            hasReportedDistance = true
            lastReportedDistance = Double(d)
            metrics.totalDistanceMeters = .measured(Double(d))
        }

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
           let dist = metrics.totalDistanceMeters?.value,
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

        if !hasReportedDistance {
            if let prev = lastSpeedSample {
                let dt = time.timeIntervalSince(prev.time)
                if dt > 0, dt <= configuration.maxIntegrationGapSeconds {
                    // Trapezoidal integration, km/h -> m/s.
                    integratedDistanceMeters += (prev.kmh + speed) / 2 / 3.6 * dt
                }
            }
            metrics.totalDistanceMeters = .calculated(integratedDistanceMeters)
        }
        lastSpeedSample = (time, speed)
    }

    private mutating func startNewSession() {
        integratedDistanceMeters = 0
        lastSpeedSample = nil
        movingStartedAt = nil
        hasReportedElapsed = false
        lastReportedDistance = nil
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
