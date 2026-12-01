import XCTest
@testable import T3Core

final class OtherCharacteristicsTests: XCTestCase {

    func testFitnessMachineFeatureFixtures() throws {
        for v in try Fixtures.vectors("fitnessMachineFeature") {
            let e = try XCTUnwrap(v["expected"] as? [String: Any])
            let f = try FitnessMachineFeatures.parse(bytes(v["hex"] as! String))
            XCTAssertEqual(Int(f.machineFeatures), e["machineFeatures"] as? Int)
            XCTAssertEqual(Int(f.targetSettingFeatures), e["targetSettingFeatures"] as? Int)
            XCTAssertEqual(f.supportsTotalDistance, e["supportsTotalDistance"] as? Bool)
            XCTAssertEqual(f.supportsInclination, e["supportsInclination"] as? Bool)
            XCTAssertEqual(f.supportsElapsedTime, e["supportsElapsedTime"] as? Bool)
            XCTAssertEqual(f.supportedTargetSettings.count, Int(f.targetSettingFeatures).nonzeroBitCount)
        }
        XCTAssertThrowsError(try FitnessMachineFeatures.parse([0x3D, 0x16]))
    }

    func testSupportedRangeFixtures() throws {
        for v in try Fixtures.vectors("supportedSpeedRange") {
            let e = try XCTUnwrap(v["expected"] as? [String: Double])
            let r = try SupportedRange.parseSpeed(bytes(v["hex"] as! String))
            XCTAssertEqual(r.minimum, e["minimum"]!, accuracy: 1e-9)
            XCTAssertEqual(r.maximum, e["maximum"]!, accuracy: 1e-9)
            XCTAssertEqual(r.increment, e["increment"]!, accuracy: 1e-9)
        }
        for v in try Fixtures.vectors("supportedInclinationRange") {
            let e = try XCTUnwrap(v["expected"] as? [String: Double])
            let r = try SupportedRange.parseInclination(bytes(v["hex"] as! String))
            XCTAssertEqual(r.minimum, e["minimum"]!, accuracy: 1e-9)
            XCTAssertEqual(r.maximum, e["maximum"]!, accuracy: 1e-9)
            XCTAssertEqual(r.increment, e["increment"]!, accuracy: 1e-9)
        }
    }

    func testFitnessMachineStatusFixtures() throws {
        func key(_ s: FitnessMachineStatus) -> String {
            switch s {
            case .reset: return "reset"
            case .stoppedByUser: return "stoppedByUser"
            case .pausedByUser: return "pausedByUser"
            case .stoppedBySafetyKey: return "stoppedBySafetyKey"
            case .startedOrResumedByUser: return "startedOrResumedByUser"
            case let .targetSpeedChanged(k): return "targetSpeedChanged:\(k)"
            case let .targetInclineChanged(p): return "targetInclineChanged:\(p)"
            case .controlPermissionLost: return "controlPermissionLost"
            case let .other(op, _): return "other:\(op)"
            }
        }
        for v in try Fixtures.vectors("fitnessMachineStatus") {
            XCTAssertEqual(key(try FitnessMachineStatus.parse(bytes(v["hex"] as! String))), v["expected"] as? String)
        }
        XCTAssertEqual(try FitnessMachineStatus.parse([0x10, 0xAB]), .other(opCode: 0x10, parameterHex: "AB"))
        XCTAssertThrowsError(try FitnessMachineStatus.parse([]))
        XCTAssertThrowsError(try FitnessMachineStatus.parse([0x05, 0xE8])) // truncated target speed
    }

    func testAdvertisementServiceDataFixtures() throws {
        for v in try Fixtures.vectors("ftmsAdvertisementServiceData") {
            let e = try XCTUnwrap(v["expected"] as? [String: Bool])
            let a = try FTMSAdvertisementData.parse(bytes(v["hex"] as! String))
            XCTAssertEqual(a.fitnessMachineAvailable, e["fitnessMachineAvailable"])
            XCTAssertEqual(a.isTreadmill, e["isTreadmill"])
        }
    }

    func testAdvertisementRecordTreadmillDetection() {
        let withServiceData = AdvertisementRecord(serviceUUIDs: ["1826"], serviceDataHex: ["00001826-0000-1000-8000-00805F9B34FB": "012000"])
        XCTAssertTrue(withServiceData.advertisesFTMS)
        XCTAssertFalse(withServiceData.looksLikeTreadmill, "indoor bike must not be mistaken for a treadmill")

        let uuidOnly = AdvertisementRecord(serviceUUIDs: ["1826"])
        XCTAssertTrue(uuidOnly.looksLikeTreadmill, "FTMS without service data is a candidate")

        XCTAssertFalse(AdvertisementRecord(serviceUUIDs: ["180D"]).looksLikeTreadmill)
    }

    func testTrainingStatus() throws {
        let s = try TrainingStatus.parse([0x00, 0x0D])
        XCTAssertEqual(s.name, "Manual Mode (Quick Start)")
        let t = try TrainingStatus.parse([0x01, 0x01] + Array("Ready".utf8))
        XCTAssertEqual(t.text, "Ready")
    }
}
