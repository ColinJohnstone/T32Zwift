import XCTest
@testable import T3Core

final class WorkoutSimulatorTests: XCTestCase {

    func testThirtyMinuteWorkoutShape() {
        let samples = WorkoutSimulator().run()
        XCTAssertEqual(samples.count, 1800)
        XCTAssertEqual(WorkoutProfile.thirtyMinuteIntervals.durationSeconds, 1800)

        // Plateau speeds per segment = 17,940 km/h·s / 3.6 = 4,983 m; ramps shave a little.
        let distance = samples.last!.distanceMeters
        XCTAssertEqual(distance, 4983, accuracy: 50)
        XCTAssertEqual(samples.map(\.speedKmh).max(), 12.5)
        XCTAssertEqual(samples.map(\.inclinePercent).max(), 4.0)
        XCTAssertEqual(samples.last!.speedKmh, 7.0)
        // Every segment target is actually reached.
        for seg in WorkoutProfile.thirtyMinuteIntervals.segments {
            XCTAssertTrue(samples.contains { $0.segmentLabel == seg.label && $0.speedKmh == seg.speedKmh }, seg.label)
        }
    }

    func testSimulatedWorkoutThroughDecoderAndEngine() throws {
        var sim = WorkoutSimulator()
        sim.reportsAverageSpeed = true
        sim.reportsElevationGain = true
        let samples = sim.run()
        var engine = MetricsEngine()
        var notifications = 0
        for s in samples {
            for n in s.notifications {
                XCTAssertLessThanOrEqual(n.count, 20)
                XCTAssertEqual(engine.ingest(raw: n, at: Date.t0.plus(Double(s.second))), [])
                notifications += 1
            }
        }
        XCTAssertGreaterThanOrEqual(notifications, samples.count)
        let m = engine.snapshot(at: Date.t0.plus(1799), connectionState: .streaming)
        XCTAssertEqual(m.totalDistanceMeters, .measured(Double(UInt32(samples.last!.distanceMeters))))
        XCTAssertEqual(m.instantaneousSpeedKmh, .measured(7.0))
        XCTAssertEqual(m.inclinePercent, .measured(0.0))
        XCTAssertEqual(m.elapsedTimeSeconds, .measured(1800))
        XCTAssertEqual(m.paceSecondsPerKm!.value, 3600 / 7.0, accuracy: 1e-9)
        XCTAssertFalse(m.isStale)
        XCTAssertEqual(engine.statistics.packetsRejected, 0)
    }

    func testDropoutProducesStaleness() {
        var sim = WorkoutSimulator()
        sim.dropouts = [600 ... 619]
        let samples = sim.run()
        XCTAssertTrue(samples[600 ... 619].allSatisfy { $0.notifications.isEmpty })
        var engine = MetricsEngine()
        for s in samples.prefix(610) {
            for n in s.notifications { engine.ingest(raw: n, at: Date.t0.plus(Double(s.second))) }
        }
        XCTAssertTrue(engine.snapshot(at: Date.t0.plus(609), connectionState: .streaming).isStale)
    }

    func testSimulatedConnectionInterruptionDrivesReconnect() {
        // State machine + simulator together: a dropout longer than dataLostAfter
        // must end in a reconnect, then streaming again when data resumes.
        var m = ConnectionStateMachine()
        m.handle(.start(targetID: nil))
        m.handle(.discovered(deviceID: "SIM", advertisesTreadmill: true))
        m.handle(.connected)
        m.handle(.servicesDiscovered(hasTreadmillData: true))
        m.handle(.subscribed)
        m.handle(.dataReceived)
        m.handle(.timerFired(.stale))
        m.handle(.timerFired(.dataLost))
        XCTAssertEqual(m.state, .reconnecting(attempt: 1, delaySeconds: 1))
        m.handle(.timerFired(.reconnect))
        m.handle(.discovered(deviceID: "SIM", advertisesTreadmill: true))
        m.handle(.connected)
        m.handle(.servicesDiscovered(hasTreadmillData: true))
        m.handle(.subscribed)
        m.handle(.dataReceived)
        XCTAssertEqual(m.state, .streaming)
    }
}

final class DiagnosticsTests: XCTestCase {

    private func sampleServices() -> [GATTServiceInfo] {
        [
            GATTServiceInfo(uuid: "1800", characteristics: [GATTCharacteristicInfo(uuid: "2A00", properties: ["read"])]),
            GATTServiceInfo(uuid: "00001826-0000-1000-8000-00805F9B34FB", characteristics: [
                GATTCharacteristicInfo(uuid: "2ACC", properties: ["read"], valueHex: "3D16000003000000"),
                GATTCharacteristicInfo(uuid: "2ACD", properties: ["notify"], descriptors: ["2902"]),
                GATTCharacteristicInfo(uuid: "2AD9", properties: ["write", "indicate"], descriptors: ["2902"]),
            ]),
        ]
    }

    func testProtocolIdentification() {
        XCTAssertEqual(ProtocolIdentifier.identify(sampleServices()), .ftmsTreadmill)
        XCTAssertEqual(ProtocolIdentifier.identify([GATTServiceInfo(uuid: "1826", characteristics: [
            GATTCharacteristicInfo(uuid: "2AD2", properties: ["notify"])])]),
                       .ftmsWithoutTreadmillData(characteristics: ["2AD2"]))
        XCTAssertEqual(ProtocolIdentifier.identify([GATTServiceInfo(uuid: "1814")]), .runningSpeedAndCadence)
        let vendor = GATTServiceInfo(uuid: "6E400001-B5A3-F393-E0A9-E50E24DCCA9E", characteristics: [
            GATTCharacteristicInfo(uuid: "6E400003-B5A3-F393-E0A9-E50E24DCCA9E", properties: ["notify"])])
        XCTAssertEqual(ProtocolIdentifier.identify([vendor]),
                       .proprietary(candidateServices: ["6E400001-B5A3-F393-E0A9-E50E24DCCA9E"],
                                    notifyingCharacteristics: ["6E400003-B5A3-F393-E0A9-E50E24DCCA9E"]))
        XCTAssertEqual(ProtocolIdentifier.identify([GATTServiceInfo(uuid: "180A")]), .unknown)
    }

    func testReadOnlyPolicy() {
        for uuid in ["2AD9", "2ACD", "2ACC", "1234", "6E400002-B5A3-F393-E0A9-E50E24DCCA9E"] {
            XCTAssertFalse(ReadOnlyPolicy.mayWriteCharacteristicValue(uuid), uuid)
        }
        XCTAssertFalse(ReadOnlyPolicy.maySubscribe(to: "00002AD9-0000-1000-8000-00805F9B34FB"))
        XCTAssertTrue(ReadOnlyPolicy.maySubscribe(to: "2ACD"))
        XCTAssertFalse(ReadOnlyPolicy.maySubscribe(to: "8ec90003-f315-4f60-9fb8-838830daea50"), "Nordic DFU (present on the T3)")
        XCTAssertTrue(ReadOnlyPolicy.maySubscribe(to: "A026E01D-0A7D-4AB3-97FA-F1500F9FEB8B"), "vendor data stream is fine")
        XCTAssertTrue(ReadOnlyPolicy.maySubscribe(to: "2ADA"))
    }

    func testRecorderDecodesKnownCharacteristics() {
        var r = DiagnosticRecorder()
        r.record(.notification, at: .t0, characteristic: "2ACD", bytes: bytes("0C04D2049A10000A00FF7FFA05"))
        r.record(.notification, at: .t0, characteristic: "2ACD", bytes: bytes("0400E8"))
        r.record(.read, at: .t0, characteristic: "2ACC", bytes: bytes("3D16000003000000"))
        r.record(.notification, at: .t0, characteristic: "2ADA", bytes: [0x04])
        XCTAssertEqual(r.events[0].decoded, "flags=0x040C speed=12.34km/h distance=4250m incline=1.0% elapsed=1530s")
        XCTAssertTrue(r.events[1].decoded!.contains("TRUNCATED at instantaneousSpeed (3 bytes)"), r.events[1].decoded!)
        XCTAssertTrue(r.events[2].decoded!.contains("Total Distance"))
        XCTAssertEqual(r.events[3].decoded, "Started / resumed by user")
        XCTAssertEqual(r.events.map(\.id), [0, 1, 2, 3])
    }

    func testRecorderCapacityIsBounded() {
        var r = DiagnosticRecorder(capacity: 3)
        for i in 0 ..< 5 { r.record(.info, at: .t0, message: "\(i)") }
        XCTAssertEqual(r.events.map(\.message), ["2", "3", "4"])
    }

    func testJSONExportRoundTrip() throws {
        var r = DiagnosticRecorder()
        r.record(.notification, at: Date.t0.plus(0.123), characteristic: "2ACD", bytes: bytes("0000E803"))
        let export = DiagnosticExport(
            appVersion: "0.1.0", exportedAt: .t0, host: "test", isSimulated: true, notes: "unit test",
            devices: [DiscoveredDeviceRecord(id: "ABC", name: "Track Connect", rssi: -60, firstSeen: .t0, lastSeen: .t0,
                                             advertisement: AdvertisementRecord(localName: "Track Connect", serviceUUIDs: ["1826"],
                                                                                serviceDataHex: ["1826": "010100"]))],
            connectedDevice: ConnectedDeviceRecord(id: "ABC", name: "Track Connect", services: sampleServices()),
            events: r.events)
        let data = try DiagnosticExporter.json(export)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(text.contains("\"isSimulated\" : true"))
        XCTAssertTrue(text.contains("2026-05-28T20:26:40.123Z") || text.contains(".123Z"))
        let back = try DiagnosticExporter.decodeJSON(data)
        // Timestamps are exported at millisecond precision, so compare the
        // re-encoded form (idempotence) plus the fields that matter.
        XCTAssertEqual(try DiagnosticExporter.json(back), data)
        XCTAssertEqual(back.events.first?.timestamp.timeIntervalSince1970 ?? 0, Date.t0.plus(0.123).timeIntervalSince1970, accuracy: 0.0005)
        XCTAssertEqual(back.events.first?.hex, "0000E803")
        XCTAssertEqual(back.connectedDevice?.services, export.connectedDevice?.services)
        XCTAssertEqual(back.connectedDevice?.identifiedProtocol, .ftmsTreadmill)
        XCTAssertEqual(back.devices.first?.advertisement.ftms?.isTreadmill, true)
    }

    /// Writes a simulated export produced by the Swift exporter so CI can feed
    /// it to the Python analyser (Tools/Diagnostics/analyze_export.py). Only
    /// runs when T3_INTEROP_EXPORT is set.
    func testWritesInteropExportWhenRequested() throws {
        guard let path = ProcessInfo.processInfo.environment["T3_INTEROP_EXPORT"] else { return }
        var sim = WorkoutSimulator()
        sim.dropouts = [600 ... 619]
        var recorder = DiagnosticRecorder()
        for s in sim.run().prefix(900) {
            for n in s.notifications {
                recorder.record(.notification, at: Date.t0.plus(Double(s.second)), characteristic: "2ACD", bytes: n)
            }
        }
        let export = DiagnosticExport(
            appVersion: "test", exportedAt: .t0, host: "swift-test", isSimulated: true,
            notes: "interop test export (simulated)",
            devices: [DiscoveredDeviceRecord(id: "SIM", name: "SIM-T3", rssi: -50, firstSeen: .t0, lastSeen: .t0,
                                             advertisement: AdvertisementRecord(localName: "SIM-T3", serviceUUIDs: ["1826"],
                                                                                serviceDataHex: ["1826": "010100"]))],
            connectedDevice: ConnectedDeviceRecord(id: "SIM", name: "SIM-T3", services: sampleServices()),
            events: recorder.events)
        try DiagnosticExporter.json(export).write(to: URL(fileURLWithPath: path))
    }

    func testScanLogOfNonExportedDevicesIsRedacted() {
        let t3 = "11111111-2222-3333-4444-555555555555"
        let events = [
            DiagnosticEvent(id: 0, timestamp: .t0, kind: .scan, message: "discovered Someone’s iPad AAAA-1111 rssi -92 services []"),
            DiagnosticEvent(id: 1, timestamp: .t0, kind: .scan, message: "discovered Treadmill \(t3) rssi -64 services []"),
            DiagnosticEvent(id: 2, timestamp: .t0, kind: .scan, message: "FTMS advertiser: Treadmill service data 010100 → Treadmill"),
            DiagnosticEvent(id: 3, timestamp: .t0, kind: .connect, message: "connected to Treadmill"),
        ]
        let out = DiagnosticPrivacy.redactScanEvents(events, keepingDeviceIDs: [t3])
        XCTAssertEqual(out[0].message, "discovered a non-FTMS device (details omitted from export)")
        XCTAssertFalse(out.contains { ($0.message ?? "").contains("iPad") })
        XCTAssertEqual(out[1].message, events[1].message)
        XCTAssertEqual(out[2].message, events[2].message)
        XCTAssertEqual(out[3].message, events[3].message)
        XCTAssertEqual(out.map(\.id), [0, 1, 2, 3])
    }

    func testFootPodRSCMeasurementEncoding() throws {
        // 10 km/h = 2.7778 m/s = 711.1/256 -> 711; 1234.5 m -> 12345 dm; >= 8 km/h so "running".
        let b = RunningSpeedCadence.encodeMeasurement(speedKmh: 10, totalDistanceMeters: 1234.56)
        XCTAssertEqual(Hex.encode(b), "06C702003930" + "0000")
        let d = try RunningSpeedCadence.decodeMeasurement(b)
        XCTAssertEqual(d.speedKmh, 10, accuracy: 0.01)
        XCTAssertEqual(d.totalDistanceMeters!, 1234.5, accuracy: 1e-9)
        XCTAssertEqual(d.cadence, 0)
        XCTAssertTrue(d.running)
        XCTAssertFalse(try RunningSpeedCadence.decodeMeasurement(RunningSpeedCadence.encodeMeasurement(speedKmh: 5, totalDistanceMeters: nil)).running)

        // Running flag at >= 8 km/h; no distance field when unknown.
        let r = RunningSpeedCadence.encodeMeasurement(speedKmh: 12, totalDistanceMeters: nil)
        XCTAssertEqual(r.count, 4)
        XCTAssertEqual(r[0], 0x04)
        XCTAssertEqual(try RunningSpeedCadence.decodeMeasurement(r).speedKmh, 12, accuracy: 0.01)

        // Negative / absurd inputs are clamped, never wrap.
        XCTAssertEqual(Array(RunningSpeedCadence.encodeMeasurement(speedKmh: -5, totalDistanceMeters: -1)[1...2]), [0, 0])
        XCTAssertEqual(RunningSpeedCadence.featureValue, [0x06, 0x00])
    }

    func testZwiftRelayReproducesRealT3PacketsExactly() throws {
        let original = bytes("BE17E10000000000000000FF7F00000000000100FFFFFF00141E00FF7F0000")
        let packet = try TreadmillDataParser.parse(original)
        // Large link (iPad / Apple TV): forwarded byte-for-byte.
        XCTAssertEqual(TreadmillDataEncoder.encodeFragmented(packet, maxLength: 182), [original])
        // Small link (20-byte notifications): split, nothing lost.
        let fragments = TreadmillDataEncoder.encodeFragmented(packet, maxLength: 20)
        XCTAssertGreaterThan(fragments.count, 1)
        XCTAssertTrue(fragments.allSatisfy { $0.count <= 20 })
        var engine = MetricsEngine()
        for f in fragments { XCTAssertEqual(engine.ingest(raw: f, at: .t0), []) }
        let m = engine.snapshot(at: .t0, connectionState: .streaming)
        XCTAssertEqual(m.instantaneousSpeedKmh, .measured(2.25))
        XCTAssertEqual(m.inclinePercent, .measured(0.0))
        XCTAssertEqual(m.elapsedTimeSeconds, .measured(30))
    }

    func testInclineBroadcastEncoding() throws {
        let b = InclineBroadcast.encode(inclinePercent: -2.5, speedKmh: 9.65)
        XCTAssertEqual(Hex.encode(b), "03E7FFC503") // flags 3, -25 = 0xFFE7, 965 = 0x03C5
        let d = try InclineBroadcast.decode(b)
        XCTAssertEqual(d.inclinePercent!, -2.5, accuracy: 1e-9)
        XCTAssertEqual(d.speedKmh!, 9.65, accuracy: 1e-9)
        let none = try InclineBroadcast.decode(InclineBroadcast.encode(inclinePercent: nil, speedKmh: 5))
        XCTAssertNil(none.inclinePercent, "unknown incline is never sent as 0")
        XCTAssertEqual(InclineBroadcast.serviceUUID.count, 36)
    }

    func testCSVQuoting() {
        let events = [DiagnosticEvent(id: 7, timestamp: .t0, kind: .error, characteristic: "2ACD", hex: "00",
                                      message: "bad, \"quoted\"", decoded: nil)]
        let csv = DiagnosticExporter.csv(events)
        let lines = csv.split(separator: "\n")
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[0], "id,timestamp,kind,characteristic,characteristic_name,hex,decoded,message")
        XCTAssertTrue(lines[1].hasSuffix(",\"bad, \"\"quoted\"\"\""))
        XCTAssertTrue(lines[1].contains(",Treadmill Data,"))
    }
}
