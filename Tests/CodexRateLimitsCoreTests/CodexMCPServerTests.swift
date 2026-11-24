import Foundation
import XCTest
@testable import CodexRateLimitsCore

final class CodexMCPServerTests: XCTestCase {
    private func runSession(input: Data, maximumLineBytes: Int = 1024) throws -> [[String: Any]] {
        let inputPipe = Pipe()
        let outputPipe = Pipe()
        try inputPipe.fileHandleForWriting.write(contentsOf: input)
        try inputPipe.fileHandleForWriting.close()

        CodexMCPServer.serve(
            inputFD: inputPipe.fileHandleForReading.fileDescriptor,
            outputFD: outputPipe.fileHandleForWriting.fileDescriptor,
            maximumLineBytes: maximumLineBytes,
            callTool: { name in
                if name == "get_codex_status" { return "{\"ok\":true}" }
                throw RuntimeError("tool failed: \(name)")
            }
        )
        try outputPipe.fileHandleForWriting.close()
        let output = try outputPipe.fileHandleForReading.readToEnd() ?? Data()
        let lines = output.split(separator: 0x0A).filter { !$0.isEmpty }
        return try lines.map { line in
            let object = try JSONSerialization.jsonObject(with: Data(line))
            return try XCTUnwrap(object as? [String: Any])
        }
    }

    func testHandlesRequestsIgnoresNotificationsAndReturnsParseErrorsForMalformedAndOversizedLines() throws {
        let oversized = String(repeating: "a", count: 300)
        let payload = [
            "",
            #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#,
            "{malformed json",
            #"{"jsonrpc":"2.0","id":1,"method":"ping"}"#,
            #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"get_codex_status"}}"#,
            #"{"jsonrpc":"2.0","id":3,"method":"unknown/method"}"#,
            #"{"jsonrpc":"2.0","id":4,"method":"ping","extra":""# + oversized + #""}"#,
            #"{"jsonrpc":"2.0","id":5,"method":"ping"}"#,
        ].joined(separator: "\r\n") + "\r\n"

        let responses = try runSession(input: Data(payload.utf8), maximumLineBytes: 200)
        XCTAssertEqual(responses.count, 6)

        // Malformed JSON -> -32700 Parse error with null id.
        XCTAssertTrue(responses[0]["id"] is NSNull)
        XCTAssertEqual((responses[0]["error"] as? [String: Any])?["code"] as? Int, -32700)

        // Valid ping -> empty result.
        XCTAssertEqual(responses[1]["id"] as? Int, 1)
        XCTAssertNotNil(responses[1]["result"] as? [String: Any])

        // Valid tool call -> text content.
        XCTAssertEqual(responses[2]["id"] as? Int, 2)
        let content = ((responses[2]["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first
        XCTAssertEqual(content?["text"] as? String, "{\"ok\":true}")

        // Unknown method -> -32601.
        XCTAssertEqual(responses[3]["id"] as? Int, 3)
        XCTAssertEqual((responses[3]["error"] as? [String: Any])?["code"] as? Int, -32601)

        // Oversized line -> -32700, followed by recovery on the next valid line.
        XCTAssertTrue(responses[4]["id"] is NSNull)
        XCTAssertEqual((responses[4]["error"] as? [String: Any])?["code"] as? Int, -32700)

        XCTAssertEqual(responses[5]["id"] as? Int, 5)
        XCTAssertNotNil(responses[5]["result"] as? [String: Any])
    }
}
