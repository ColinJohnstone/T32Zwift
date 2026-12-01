import XCTest
@testable import T3Core

final class TreadmillDataFixtureTests: XCTestCase {

    private func fields(_ p: TreadmillDataPacket) -> [String: Double?] {
        [
            "instantaneousSpeedKmh": p.instantaneousSpeedKmh,
            "averageSpeedKmh": p.averageSpeedKmh,
            "totalDistanceMeters": p.totalDistanceMeters.map(Double.init),
            "inclinationPercent": p.inclinationPercent,
            "rampAngleDegrees": p.rampAngleDegrees,
            "positiveElevationGainMeters": p.positiveElevationGainMeters,
            "negativeElevationGainMeters": p.negativeElevationGainMeters,
            "instantaneousPaceKmPerMin": p.instantaneousPaceKmPerMin,
            "averagePaceKmPerMin": p.averagePaceKmPerMin,
            "totalEnergyKcal": p.totalEnergyKcal.map(Double.init),
            "energyPerHourKcal": p.energyPerHourKcal.map(Double.init),
            "energyPerMinuteKcal": p.energyPerMinuteKcal.map(Double.init),
            "heartRateBpm": p.heartRateBpm.map(Double.init),
            "metabolicEquivalent": p.metabolicEquivalent,
            "elapsedTimeSeconds": p.elapsedTimeSeconds.map(Double.init),
            "remainingTimeSeconds": p.remainingTimeSeconds.map(Double.init),
            "forceOnBeltNewtons": p.forceOnBeltNewtons.map(Double.init),
            "powerOutputWatts": p.powerOutputWatts.map(Double.init),
        ]
    }

    func testSharedFixtureVectors() throws {
        let vectors = try Fixtures.vectors("treadmillData")
        XCTAssertGreaterThanOrEqual(vectors.count, 15, "fixture file not loaded correctly")

        for v in vectors {
            let name = v["name"] as? String ?? "?"
            let hex = try XCTUnwrap(v["hex"] as? String)
            let input = bytes(hex)

            if let expectedError = v["expectError"] as? String {
                XCTAssertThrowsError(try TreadmillDataParser.parse(input), name) { error in
                    switch (expectedError, error as? FTMSParseError) {
                    case ("empty", .empty?), ("truncated", .truncated?): break
                    default: XCTFail("\(name): expected \(expectedError), got \(error)")
                    }
                }
                continue
            }

            let packet: TreadmillDataPacket
            do { packet = try TreadmillDataParser.parse(input) } catch {
                XCTFail("\(name): unexpected error \(error)"); continue
            }
            let expected = try XCTUnwrap(v["expected"] as? [String: Any], name)

            XCTAssertEqual(packet.truncatedGroup, v["expectTruncated"] as? String, "\(name) truncatedGroup")
            XCTAssertEqual(Int(packet.flags), expected["flags"] as? Int, "\(name) flags")
            XCTAssertEqual(Int(packet.unknownFlags), expected["unknownFlags"] as? Int ?? 0, "\(name) unknownFlags")
            XCTAssertEqual(packet.trailingByteCount, expected["trailingByteCount"] as? Int ?? 0, "\(name) trailing")

            for (key, actual) in fields(packet) {
                if let want = (expected[key] as? NSNumber)?.doubleValue {
                    guard let got = actual else { XCTFail("\(name).\(key): expected \(want), got nil"); continue }
                    XCTAssertEqual(got, want, accuracy: 1e-9, "\(name).\(key)")
                } else {
                    XCTAssertNil(actual, "\(name).\(key) should be absent")
                }
            }
            // Expected keys must all be real fields (catches fixture typos).
            for key in expected.keys where !["flags", "unknownFlags", "trailingByteCount"].contains(key) {
                XCTAssertNotNil(fields(packet).index(forKey: key), "\(name): unknown fixture key \(key)")
            }
        }
    }
}

final class TreadmillDataParserTests: XCTestCase {

    func testMoreDataBitIsInverted() throws {
        // Bit 0 clear -> speed present.
        XCTAssertEqual(try TreadmillDataParser.parse([0x00, 0x00, 0xE8, 0x03]).instantaneousSpeedKmh, 10.0)
        // Bit 0 set -> speed absent, nothing else flagged.
        let p = try TreadmillDataParser.parse([0x01, 0x00])
        XCTAssertNil(p.instantaneousSpeedKmh)
        XCTAssertTrue(p.moreData)
    }

    func testLittleEndianUInt24Distance() throws {
        let p = try TreadmillDataParser.parse(bytes("0400E80340E201"))
        XCTAssertEqual(p.totalDistanceMeters, 123_456)
    }

    func testInclinationNotAvailableSentinel() throws {
        let p = try TreadmillDataParser.parse(bytes("0800E803FF7FFF7F"))
        XCTAssertNil(p.inclinationPercent)
        XCTAssertNil(p.rampAngleDegrees)
    }

    func testSpeedResolutionIsHundredths() throws {
        // 0x0001 = 0.01 km/h ; 0xFFFF = 655.35 km/h (decoder reports, engine rejects as implausible)
        XCTAssertEqual(try TreadmillDataParser.parse([0, 0, 0x01, 0x00]).instantaneousSpeedKmh!, 0.01, accuracy: 1e-12)
        XCTAssertEqual(try TreadmillDataParser.parse([0, 0, 0xFF, 0xFF]).instantaneousSpeedKmh!, 655.35, accuracy: 1e-9)
    }

    func testRoundTripRandomPackets() throws {
        var rng = SeededGenerator(seed: 42)
        for _ in 0 ..< 2_000 {
            var p = TreadmillDataPacket()
            func maybe<T>(_ v: @autoclosure () -> T) -> T? { Bool.random(using: &rng) ? v() : nil }
            p.instantaneousSpeedKmh = maybe(Double(Int.random(in: 0 ... 2500, using: &rng)) / 100)
            p.averageSpeedKmh = maybe(Double(Int.random(in: 0 ... 2500, using: &rng)) / 100)
            p.totalDistanceMeters = maybe(UInt32.random(in: 0 ... 0xFFFFFF, using: &rng))
            if Bool.random(using: &rng) {
                p.inclinationPercent = Double(Int.random(in: -100 ... 400, using: &rng)) / 10
                p.rampAngleDegrees = Double(Int.random(in: -100 ... 200, using: &rng)) / 10
            }
            if Bool.random(using: &rng) {
                p.positiveElevationGainMeters = Double(Int.random(in: 0 ... 9999, using: &rng)) / 10
                p.negativeElevationGainMeters = Double(Int.random(in: 0 ... 9999, using: &rng)) / 10
            }
            p.heartRateBpm = maybe(Int.random(in: 40 ... 220, using: &rng))
            p.elapsedTimeSeconds = maybe(Int.random(in: 0 ... 65535, using: &rng))
            p.remainingTimeSeconds = maybe(Int.random(in: 0 ... 65535, using: &rng))

            let wire = TreadmillDataEncoder.encode(p)
            var decoded = try TreadmillDataParser.parse(wire)
            decoded.flags = 0; decoded.unknownFlags = 0
            var original = p
            original.flags = 0; original.unknownFlags = 0
            XCTAssertEqual(decoded, original, "wire \(Hex.encode(wire))")
        }
    }

    func testFragmentationKeepsEveryNotificationWithin20BytesAndPreservesValues() throws {
        let full = try TreadmillDataParser.parse(bytes("FE1F1A04DB0340E20119000E007B0005000202FA000C030D9862080758022D00D200"))
        let fragments = TreadmillDataEncoder.encodeFragmented(full, maxLength: 20)
        XCTAssertGreaterThan(fragments.count, 1)
        XCTAssertTrue(fragments.allSatisfy { $0.count <= 20 }, fragments.map(\.count).description)

        let decoded = try fragments.map(TreadmillDataParser.parse)
        // Only the final fragment carries the speed (More Data = 0).
        XCTAssertTrue(decoded.dropLast().allSatisfy { $0.moreData && $0.instantaneousSpeedKmh == nil })
        XCTAssertEqual(decoded.last?.instantaneousSpeedKmh, 10.5)

        // Merged, the fragments reproduce every field.
        var engine = MetricsEngine()
        for d in decoded { engine.ingest(d, at: .t0) }
        let m = engine.snapshot(at: .t0, connectionState: .streaming)
        XCTAssertEqual(m.totalDistanceMeters, .measured(123_456))
        XCTAssertEqual(m.inclinePercent, .measured(2.5))
        XCTAssertEqual(m.elapsedTimeSeconds, .measured(1800))
        XCTAssertEqual(m.heartRateBpm, .measured(152))
        XCTAssertEqual(m.averageSpeedKmh, .measured(9.87))
    }

    func testHexHelpers() {
        XCTAssertEqual(Hex.encode([0x0C, 0x04, 0xFF]), "0C04FF")
        XCTAssertEqual(Hex.decode("0c 04:ff"), [0x0C, 0x04, 0xFF])
        XCTAssertEqual(Hex.decode("<0c04ff>"), [0x0C, 0x04, 0xFF])
        XCTAssertEqual(Hex.decode("0x0C04"), [0x0C, 0x04])
        XCTAssertNil(Hex.decode("0C0"))
        XCTAssertNil(Hex.decode("ZZ"))
    }

    func testUUIDNormalisation() {
        XCTAssertEqual(GATTUUID.normalize("00002acd-0000-1000-8000-00805f9b34fb"), "2ACD")
        XCTAssertEqual(GATTUUID.normalize("0x2acd"), "2ACD")
        XCTAssertEqual(GATTUUID.normalize("6E400001-B5A3-F393-E0A9-E50E24DCCA9E"), "6E400001-B5A3-F393-E0A9-E50E24DCCA9E")
        XCTAssertEqual(GATTUUID.name(for: "2acd"), "Treadmill Data")
    }
}
