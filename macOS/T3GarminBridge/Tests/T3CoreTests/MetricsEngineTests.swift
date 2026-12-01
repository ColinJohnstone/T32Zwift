import XCTest
@testable import T3Core

final class UnitConversionTests: XCTestCase {
    func testSpeedConversion() {
        XCTAssertEqual(UnitConversion.kmhToMph(16.09344), 10.0, accuracy: 1e-9)
        XCTAssertEqual(UnitConversion.mphToKmh(6.0), 9.656064, accuracy: 1e-9)
    }

    func testPaceConversion() {
        XCTAssertEqual(UnitConversion.paceSecondsPerKm(speedKmh: 12)!, 300, accuracy: 1e-9)
        XCTAssertEqual(MetricFormat.pace(UnitConversion.paceSecondsPerKm(speedKmh: 12)), "5:00")
        XCTAssertEqual(MetricFormat.pace(UnitConversion.paceSecondsPerKm(speedKmh: 10.9)), "5:30")
        XCTAssertEqual(MetricFormat.pace(UnitConversion.paceSecondsPerKm(speedKmh: 10)), "6:00")
        // 10 km/h = 579.36 s/mile -> 9:39
        XCTAssertEqual(MetricFormat.pace(UnitConversion.paceSecondsPerMile(speedKmh: 10)), "9:39")
        // 59.6 s rounds up to the next minute, not "5:60"
        XCTAssertEqual(MetricFormat.pace(359.6), "6:00")
    }

    func testPaceUndefinedWhenStopped() {
        XCTAssertNil(UnitConversion.paceSecondsPerKm(speedKmh: 0))
        XCTAssertNil(UnitConversion.paceSecondsPerKm(speedKmh: 0.5))
        XCTAssertNil(UnitConversion.paceSecondsPerKm(speedKmh: .nan))
        XCTAssertEqual(MetricFormat.pace(nil), "--:--")
    }

    func testDistanceAndDurationFormatting() {
        XCTAssertEqual(UnitConversion.metersToMiles(1609.344), 1, accuracy: 1e-12)
        XCTAssertEqual(MetricFormat.duration(125), "2:05")
        XCTAssertEqual(MetricFormat.duration(3725), "1:02:05")
        XCTAssertEqual(MetricFormat.duration(nil), "--:--")
        XCTAssertEqual(MetricFormat.decimal(4.256, places: 2), "4.26")
        XCTAssertEqual(MetricFormat.decimal(nil), "--")
    }
}

final class MetricsEngineTests: XCTestCase {

    private func packet(speed: Double? = nil, distance: UInt32? = nil, incline: Double? = nil, elapsed: Int? = nil) -> TreadmillDataPacket {
        var p = TreadmillDataPacket()
        p.instantaneousSpeedKmh = speed
        p.totalDistanceMeters = distance
        p.inclinationPercent = incline
        p.elapsedTimeSeconds = elapsed
        return p
    }

    func testPaceIsCalculatedFromMeasuredSpeed() {
        var e = MetricsEngine()
        e.ingest(packet(speed: 12), at: .t0)
        let m = e.snapshot(at: .t0, connectionState: .streaming)
        XCTAssertEqual(m.instantaneousSpeedKmh, .measured(12))
        XCTAssertEqual(m.paceSecondsPerKm?.source, .calculated)
        XCTAssertEqual(m.paceSecondsPerKm!.value, 300, accuracy: 1e-9)
    }

    func testReportedDistanceIsPreferredOverIntegration() {
        var e = MetricsEngine()
        for s in 0 ..< 10 { e.ingest(packet(speed: 10, distance: UInt32(100 + s)), at: .t0.plus(Double(s))) }
        let m = e.snapshot(at: .t0.plus(9), connectionState: .streaming)
        XCTAssertEqual(m.totalDistanceMeters, .measured(109))
    }

    func testDistanceIntegratedOnlyWhenTreadmillNeverReportsIt() {
        var e = MetricsEngine()
        for s in 0 ... 60 { e.ingest(packet(speed: 10), at: .t0.plus(Double(s))) }
        let m = e.snapshot(at: .t0.plus(60), connectionState: .streaming)
        XCTAssertEqual(m.totalDistanceMeters?.source, .calculated)
        XCTAssertEqual(m.totalDistanceMeters!.value, 10 / 3.6 * 60, accuracy: 1e-6) // 166.67 m
    }

    func testIntegrationSkipsGapsLongerThanLimit() {
        var e = MetricsEngine()
        e.ingest(packet(speed: 10), at: .t0)
        e.ingest(packet(speed: 10), at: .t0.plus(1))
        e.ingest(packet(speed: 10), at: .t0.plus(20)) // 19 s dropout: not integrated
        e.ingest(packet(speed: 10), at: .t0.plus(21))
        XCTAssertEqual(e.snapshot(at: .t0.plus(21), connectionState: .streaming).totalDistanceMeters!.value,
                       2 * 10 / 3.6, accuracy: 1e-6)
    }

    func testValuesBecomeStaleWithoutPackets() {
        var e = MetricsEngine()
        e.ingest(packet(speed: 10), at: .t0)
        XCTAssertFalse(e.snapshot(at: .t0.plus(2.9), connectionState: .streaming).isStale)
        XCTAssertTrue(e.snapshot(at: .t0.plus(3.1), connectionState: .streaming).isStale)
        // Any non-live connection state is stale regardless of age.
        XCTAssertTrue(e.snapshot(at: .t0, connectionState: .reconnecting(attempt: 1, delaySeconds: 1)).isStale)
        // Never received anything -> stale.
        XCTAssertTrue(MetricsEngine().snapshot(at: .t0, connectionState: .streaming).isStale)
    }

    func testInclineOnlyShownWhenReported() {
        var e = MetricsEngine()
        e.ingest(packet(speed: 10), at: .t0)
        XCTAssertNil(e.snapshot(at: .t0, connectionState: .streaming).inclinePercent)
        e.ingest(packet(speed: 10, incline: 2.5), at: .t0.plus(1))
        XCTAssertEqual(e.snapshot(at: .t0.plus(1), connectionState: .streaming).inclinePercent, .measured(2.5))
    }

    func testMissingFieldsStayNil() {
        var e = MetricsEngine()
        e.ingest(packet(speed: 0), at: .t0)
        let m = e.snapshot(at: .t0, connectionState: .streaming)
        XCTAssertNil(m.paceSecondsPerKm, "no pace while belt is stopped")
        XCTAssertNil(m.heartRateBpm)
        XCTAssertNil(m.remainingTimeSeconds)
        XCTAssertNil(m.elapsedTimeSeconds, "elapsed is not invented before the belt moves")
    }

    func testElapsedTimeCalculatedWhenNotReported() {
        var e = MetricsEngine()
        e.ingest(packet(speed: 0), at: .t0)
        e.ingest(packet(speed: 8), at: .t0.plus(5))
        e.ingest(packet(speed: 8), at: .t0.plus(65))
        XCTAssertEqual(e.snapshot(at: .t0.plus(65), connectionState: .streaming).elapsedTimeSeconds, .calculated(60))
    }

    func testMalformedPacketsAreRejectedAndCounted() {
        var e = MetricsEngine()
        XCTAssertEqual(e.ingest(raw: [0x04, 0x00, 0xE8], at: .t0).count, 1)
        XCTAssertEqual(e.statistics.packetsRejected, 1)
        XCTAssertNil(e.snapshot(at: .t0, connectionState: .streaming).instantaneousSpeedKmh)
    }

    func testImplausibleSpeedIsDropped() {
        var e = MetricsEngine()
        e.ingest(packet(speed: 10), at: .t0)
        let events = e.ingest(raw: [0x00, 0x00, 0xFF, 0xFF], at: .t0.plus(1)) // 655.35 km/h
        XCTAssertEqual(events, [.implausibleField("instantaneousSpeedKmh=655.35")])
        XCTAssertEqual(e.snapshot(at: .t0.plus(1), connectionState: .streaming).instantaneousSpeedKmh, .measured(10))
    }

    func testDistanceDropStartsNewSession() {
        var e = MetricsEngine()
        e.ingest(packet(speed: 10, distance: 2500, elapsed: 900), at: .t0)
        let events = e.ingest(packet(speed: 8, distance: 3, elapsed: 2), at: .t0.plus(1))
        XCTAssertEqual(events, [.sessionReset])
        let m = e.snapshot(at: .t0.plus(1), connectionState: .streaming)
        XCTAssertEqual(m.totalDistanceMeters, .measured(3))
        XCTAssertEqual(m.elapsedTimeSeconds, .measured(2))
        XCTAssertEqual(e.statistics.sessionResets, 1)
    }

    func testAverageSpeedCalculatedWhenNotReported() {
        var e = MetricsEngine()
        e.ingest(packet(speed: 12, distance: 1000, elapsed: 300), at: .t0)
        let avg = e.snapshot(at: .t0, connectionState: .streaming).averageSpeedKmh
        XCTAssertEqual(avg?.source, .calculated)
        XCTAssertEqual(avg!.value, 12, accuracy: 1e-9)
    }
}
