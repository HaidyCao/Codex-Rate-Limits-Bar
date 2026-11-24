import Foundation
import XCTest
@testable import CodexRateLimitsCore

final class AppLogTests: XCTestCase {
    func testAppendsAndRotatesOnceLogExceedsMaximumSize() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AppLogTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }

        let logURL = directory.appendingPathComponent("test.log")
        let rotatedURL = URL(fileURLWithPath: logURL.path + ".1")
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        AppLog.append("first entry", to: logURL, maxBytes: 80, timestamp: now)
        AppLog.append("second entry", to: logURL, maxBytes: 80, timestamp: now)
        let beforeRotation = try String(contentsOf: logURL, encoding: .utf8)
        XCTAssertTrue(beforeRotation.contains("first entry"))
        XCTAssertTrue(beforeRotation.contains("second entry"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: rotatedURL.path))

        // Writing once size >= maxBytes rotates the previous log to .1 and starts a fresh file.
        AppLog.append("third entry after threshold", to: logURL, maxBytes: 60, timestamp: now)
        XCTAssertTrue(FileManager.default.fileExists(atPath: rotatedURL.path))
        let rotated = try String(contentsOf: rotatedURL, encoding: .utf8)
        let current = try String(contentsOf: logURL, encoding: .utf8)
        XCTAssertTrue(rotated.contains("first entry"))
        XCTAssertTrue(rotated.contains("second entry"))
        XCTAssertTrue(current.contains("third entry after threshold"))
        XCTAssertFalse(current.contains("first entry"))
    }
}
