import Foundation
import XCTest
@testable import T3Core

/// Locates the repository's shared fixtures relative to this source file so
/// the same JSON drives the Swift, Python and Monkey C test suites.
enum Fixtures {
    static let repoRoot: URL = {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 5 { url.deleteLastPathComponent() } // T3CoreTests/Tests/T3GarminBridge/macOS/<root>
        return url
    }()

    static func json() throws -> [String: Any] {
        let url = repoRoot.appendingPathComponent("Shared/TestFixtures/ftms_fixtures.json")
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    static func vectors(_ key: String) throws -> [[String: Any]] {
        try XCTUnwrap(try json()[key] as? [[String: Any]], "fixture group \(key) missing")
    }
}

func bytes(_ hex: String, file: StaticString = #filePath, line: UInt = #line) -> [UInt8] {
    guard let b = Hex.decode(hex) else {
        XCTFail("bad hex \(hex)", file: file, line: line)
        return []
    }
    return b
}

/// Deterministic RNG so property-style tests are reproducible.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state
    }
}

extension Date {
    static let t0 = Date(timeIntervalSince1970: 1_780_000_000)
    func plus(_ s: Double) -> Date { addingTimeInterval(s) }
}
