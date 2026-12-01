import Foundation

/// Deterministic treadmill simulator used for development without hardware.
/// Everything it produces is SIMULATED and must be labelled as such in any UI
/// or export (see `DiagnosticExport.isSimulated`).
public struct WorkoutSegment: Equatable, Sendable, Codable {
    public var label: String
    public var durationSeconds: Int
    public var speedKmh: Double
    public var inclinePercent: Double

    public init(_ label: String, seconds: Int, speedKmh: Double, inclinePercent: Double) {
        self.label = label
        self.durationSeconds = seconds
        self.speedKmh = speedKmh
        self.inclinePercent = inclinePercent
    }
}

public struct WorkoutProfile: Equatable, Sendable, Codable {
    public var name: String
    public var segments: [WorkoutSegment]

    public init(name: String, segments: [WorkoutSegment]) {
        self.name = name
        self.segments = segments
    }

    public var durationSeconds: Int { segments.reduce(0) { $0 + $1.durationSeconds } }

    public func segment(at second: Int) -> WorkoutSegment? {
        var t = 0
        for s in segments {
            if second < t + s.durationSeconds { return s }
            t += s.durationSeconds
        }
        return nil
    }

    /// 30-minute interval run with incline changes (realistic T3 speeds/inclines).
    public static let thirtyMinuteIntervals = WorkoutProfile(name: "30-minute intervals", segments: [
        WorkoutSegment("Warm-up", seconds: 300, speedKmh: 8.0, inclinePercent: 1.0),
        WorkoutSegment("Interval 1", seconds: 240, speedKmh: 11.5, inclinePercent: 1.0),
        WorkoutSegment("Recovery 1", seconds: 120, speedKmh: 9.0, inclinePercent: 1.0),
        WorkoutSegment("Interval 2", seconds: 240, speedKmh: 12.0, inclinePercent: 1.0),
        WorkoutSegment("Recovery 2", seconds: 120, speedKmh: 9.0, inclinePercent: 1.0),
        WorkoutSegment("Interval 3", seconds: 240, speedKmh: 12.5, inclinePercent: 1.0),
        WorkoutSegment("Recovery 3", seconds: 120, speedKmh: 9.0, inclinePercent: 0.0),
        WorkoutSegment("Hill", seconds: 240, speedKmh: 10.0, inclinePercent: 4.0),
        WorkoutSegment("Cool-down", seconds: 180, speedKmh: 7.0, inclinePercent: 0.0),
    ])
}

public struct SimulatedSample: Equatable, Sendable {
    public var second: Int
    public var segmentLabel: String
    /// Exact simulated state (ground truth for tests).
    public var speedKmh: Double
    public var inclinePercent: Double
    public var distanceMeters: Double
    /// What a treadmill would report (quantised per FTMS resolution).
    public var packet: TreadmillDataPacket
    /// Notification payloads (fragmented to 20 bytes when needed).
    public var notifications: [[UInt8]]
}

public struct WorkoutSimulator: Sendable {
    public var profile: WorkoutProfile
    /// Belt acceleration. Real treadmills ramp roughly 0.5-1 km/h per second.
    public var accelerationKmhPerSecond = 0.8
    public var inclineRatePercentPerSecond = 0.5
    /// Fields the simulated treadmill reports. Default mirrors a typical FTMS
    /// treadmill: speed, distance, incline, elapsed time.
    public var reportsAverageSpeed = false
    public var reportsElevationGain = false
    public var fragmentTo20Bytes = true
    /// Seconds during which no notifications are produced (simulated dropout).
    public var dropouts: [ClosedRange<Int>] = []

    public init(profile: WorkoutProfile = .thirtyMinuteIntervals) { self.profile = profile }

    public func run() -> [SimulatedSample] {
        var samples: [SimulatedSample] = []
        var speed = 0.0, incline = 0.0, distance = 0.0, elevation = 0.0
        for t in 0 ..< profile.durationSeconds {
            guard let seg = profile.segment(at: t) else { break }
            let prev = speed
            speed = approach(speed, seg.speedKmh, accelerationKmhPerSecond)
            incline = approach(incline, seg.inclinePercent, inclineRatePercentPerSecond)
            let stepMeters = (prev + speed) / 2 / 3.6
            distance += stepMeters
            elevation += stepMeters * max(incline, 0) / 100

            var p = TreadmillDataPacket()
            p.instantaneousSpeedKmh = (speed * 100).rounded() / 100
            p.totalDistanceMeters = UInt32(distance)
            p.inclinationPercent = (incline * 10).rounded() / 10
            p.rampAngleDegrees = nil
            p.elapsedTimeSeconds = t + 1
            if reportsAverageSpeed { p.averageSpeedKmh = ((distance / Double(t + 1) * 3.6) * 100).rounded() / 100 }
            if reportsElevationGain {
                p.positiveElevationGainMeters = (elevation * 10).rounded() / 10
                p.negativeElevationGainMeters = 0
            }
            // Re-derive flags via the encoder for a faithful packet.
            let wire = TreadmillDataEncoder.encode(p)
            p = (try? TreadmillDataParser.parse(wire)) ?? p

            let dropped = dropouts.contains { $0.contains(t) }
            let notes = dropped ? [] : (fragmentTo20Bytes ? TreadmillDataEncoder.encodeFragmented(p) : [wire])
            samples.append(SimulatedSample(second: t, segmentLabel: seg.label, speedKmh: speed,
                                           inclinePercent: incline, distanceMeters: distance,
                                           packet: p, notifications: notes))
        }
        return samples
    }

    private func approach(_ current: Double, _ target: Double, _ rate: Double) -> Double {
        if abs(target - current) <= rate { return target }
        return current + (target > current ? rate : -rate)
    }
}
