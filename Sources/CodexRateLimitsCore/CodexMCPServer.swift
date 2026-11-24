import Darwin
import Foundation

enum CodexMCPServer {
    static let maximumLineBytes = 8 * 1_024 * 1_024

    enum ReadLineResult {
        case line(Data)
        case oversized
        case eof
    }

    static func run() {
        _ = Darwin.signal(SIGPIPE, SIG_IGN)
        let activity = MCPActivity()
        let timer = makeIdleTimer(activity: activity)
        timer?.resume()
        defer { timer?.cancel() }

        serve(inputFD: STDIN_FILENO, outputFD: STDOUT_FILENO, activity: activity)
    }

    static func serve(
        inputFD: Int32,
        outputFD: Int32,
        maximumLineBytes: Int = maximumLineBytes,
        activity: MCPActivity? = nil,
        callTool: (String) throws -> String = defaultCallTool
    ) {
        var reader = BoundedLineReader(descriptor: inputFD, maximumLineBytes: maximumLineBytes)
        while true {
            let next = reader.readLine()
            switch next {
            case .eof:
                return
            case .oversized:
                activity?.beginHandling()
                defer { activity?.endHandling() }
                let ok = writeJSONObject([
                    "jsonrpc": "2.0",
                    "id": NSNull(),
                    "error": ["code": -32700, "message": "Request line exceeded \(maximumLineBytes) bytes"],
                ], to: outputFD)
                if !ok { return }
            case .line(let lineData):
                activity?.beginHandling()
                defer { activity?.endHandling() }
                guard !LocalUsageLog.isBlankLine(lineData) else { continue }
                let keepGoing = processLine(lineData, callTool: callTool) { payload in
                    writeJSONObject(payload, to: outputFD)
                }
                if !keepGoing { return }
            }
        }
    }

    private static func makeIdleTimer(activity: MCPActivity) -> DispatchSourceTimer? {
        let timeout = idleTimeout()
        guard timeout > 0 else { return nil }

        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        let timeoutInterval = DispatchTimeInterval.milliseconds(Int(timeout * 1000))
        let repeatSeconds = min(30, max(5, timeout / 4))
        let repeatInterval = DispatchTimeInterval.milliseconds(Int(repeatSeconds * 1000))
        timer.schedule(deadline: .now() + timeoutInterval, repeating: repeatInterval)
        timer.setEventHandler {
            guard activity.shouldExit(timeout: timeout) else { return }
            appendSharedLog("mcp idle exit after \(Int(timeout))s")
            Darwin.exit(0)
        }
        return timer
    }

    private static func idleTimeout() -> TimeInterval {
        guard let raw = ProcessInfo.processInfo.environment["CODEX_MCP_IDLE_TIMEOUT_SECONDS"],
              let value = TimeInterval(raw)
        else {
            return 300
        }
        return max(0, value)
    }

    final class MCPActivity: @unchecked Sendable {
        private let lock = NSLock()
        private var lastActivity = Date()
        private var activeRequests = 0

        func beginHandling() {
            lock.lock()
            activeRequests += 1
            lastActivity = Date()
            lock.unlock()
        }

        func endHandling() {
            lock.lock()
            activeRequests = max(0, activeRequests - 1)
            lastActivity = Date()
            lock.unlock()
        }

        func shouldExit(timeout: TimeInterval) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            return activeRequests == 0 && Date().timeIntervalSince(lastActivity) >= timeout
        }
    }

    private struct BoundedLineReader {
        let descriptor: Int32
        let maximumLineBytes: Int
        private var pending = Data()
        private var reachedEOF = false

        init(descriptor: Int32, maximumLineBytes: Int) {
            self.descriptor = descriptor
            self.maximumLineBytes = maximumLineBytes
        }

        mutating func readLine() -> ReadLineResult {
            var line = Data()
            var oversized = false
            var chunk = [UInt8](repeating: 0, count: 65_536)

            while true {
                if let newline = pending.firstIndex(of: 0x0A) {
                    let segment = pending[..<newline]
                    let afterNewline = pending.index(after: newline)
                    if !oversized {
                        if line.count + segment.count > maximumLineBytes {
                            oversized = true
                            line.removeAll(keepingCapacity: false)
                        } else {
                            line.append(contentsOf: segment)
                        }
                    }
                    pending.removeSubrange(..<afterNewline)
                    if oversized { return .oversized }
                    if line.last == 0x0D { line.removeLast() }
                    return .line(line)
                }

                if !pending.isEmpty {
                    if !oversized {
                        if line.count + pending.count > maximumLineBytes {
                            oversized = true
                            line.removeAll(keepingCapacity: false)
                        } else {
                            line.append(pending)
                        }
                    }
                    pending.removeAll(keepingCapacity: true)
                }

                if reachedEOF {
                    if oversized { return .oversized }
                    if line.isEmpty { return .eof }
                    if line.last == 0x0D { line.removeLast() }
                    return .line(line)
                }

                let bytesRead = chunk.withUnsafeMutableBytes { raw -> Int in
                    guard let base = raw.baseAddress else { return 0 }
                    var result: Int
                    repeat { result = Darwin.read(descriptor, base, raw.count) } while result < 0 && errno == EINTR
                    return result
                }
                if bytesRead <= 0 {
                    reachedEOF = true
                    continue
                }
                pending.append(chunk, count: bytesRead)
            }
        }
    }

    static func processLine(
        _ lineData: Data,
        callTool: (String) throws -> String = defaultCallTool,
        write: ([String: Any]) -> Bool
    ) -> Bool {
        guard String(data: lineData, encoding: .utf8) != nil,
              let message = (try? JSONSerialization.jsonObject(with: lineData)) as? [String: Any]
        else {
            return write(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"]])
        }
        // JSON-RPC notifications omit "id" and expect no response.
        guard message.keys.contains("id") else {
            return true
        }
        return handle(message, callTool: callTool, write: write)
    }

    private static func defaultCallTool(_ name: String) throws -> String {
        switch name {
        case "get_codex_status":
            return try prettyJSON(CodexBackend.readStatus())
        case "get_codex_rate_limits":
            return try prettyJSON(CodexBackend.readRateLimits())
        case "get_codex_local_usage":
            return try prettyJSON(CodexBackend.readLocalTokenUsage())
        case "get_codex_account_usage":
            return try prettyJSON(CodexBackend.readTokenUsage())
        case "get_codex_reset_credits":
            return try prettyJSON(CodexBackend.readResetCredits())
        default:
            throw UnknownToolError(name: name)
        }
    }

    private struct UnknownToolError: Error {
        let name: String
    }

    private static func handle(
        _ message: [String: Any],
        callTool: (String) throws -> String,
        write: ([String: Any]) -> Bool
    ) -> Bool {
        let id = message["id"] ?? NSNull()
        let method = stringValue(message["method"])
        if method == "initialize" {
            return write(["jsonrpc": "2.0", "id": id, "result": [
                "protocolVersion": dictionaryValue(message["params"]).flatMap { stringValue($0["protocolVersion"]) } ?? "2024-11-05",
                "capabilities": ["tools": [:]],
                "serverInfo": ["name": "codex-usage-monitor", "version": "0.4.0"],
            ]])
        }
        if method == "tools/list" {
            return write(["jsonrpc": "2.0", "id": id, "result": ["tools": tools()]])
        }
        if method == "tools/call" {
            let params = dictionaryValue(message["params"]) ?? [:]
            let name = stringValue(params["name"]) ?? ""
            do {
                let text = try callTool(name)
                return write(["jsonrpc": "2.0", "id": id, "result": ["content": [["type": "text", "text": text]]]])
            } catch let error as UnknownToolError {
                return write(["jsonrpc": "2.0", "id": id, "error": ["code": -32602, "message": "Unknown tool: \(error.name)"]])
            } catch {
                return write(["jsonrpc": "2.0", "id": id, "error": ["code": -32000, "message": errorMessage(error)]])
            }
        }
        if method == "ping" {
            return write(["jsonrpc": "2.0", "id": id, "result": [:]])
        }
        return write(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Method not found: \(method ?? "")"]])
    }

    private static func emptyInputSchema() -> [String: Any] {
        ["type": "object", "properties": [:], "additionalProperties": false]
    }

    private static func tools() -> [[String: Any]] {
        [
            [
                "name": "get_codex_status",
                "description": "Read official Codex balances and plan limits separately from local usage estimates: Standard API equivalents and purchased-credit equivalents at current rates, not actual bills or deductions. Daily totals cover selected local logs; weekly observations cover the active account. Includes separate pricing coverage, assumptions and unpriced reasons.",
                "inputSchema": emptyInputSchema(),
            ],
            [
                "name": "get_codex_rate_limits",
                "description": "Read the current Codex weekly rate-limit snapshot.",
                "inputSchema": emptyInputSchema(),
            ],
            [
                "name": "get_codex_local_usage",
                "description": "Read today's tokens from selected local session logs, Standard API equivalents and purchased-credit equivalents at current rates. Estimates are not actual API bills, credit deductions or included plan usage. API-key, Enterprise USD and legacy Enterprise billing require their own rates. Includes independent API/credits coverage and unpriced model/mode/reason details; uncollected cloud, other-device and Work activity is outside coverage.",
                "inputSchema": emptyInputSchema(),
            ],
            [
                "name": "get_codex_account_usage",
                "description": "Read Codex account token usage summary and daily usage buckets from the local Codex app-server.",
                "inputSchema": emptyInputSchema(),
            ],
            [
                "name": "get_codex_reset_credits",
                "description": "Read available Codex rate-limit reset credits and their expiration times from the local Codex auth session.",
                "inputSchema": emptyInputSchema(),
            ],
        ]
    }

    private static func writeJSONObject(_ object: [String: Any], to descriptor: Int32) -> Bool {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object)
        else {
            return true
        }
        var framed = data
        framed.append(0x0A)
        return framed.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return true }
            var written = 0
            while written < raw.count {
                let result = Darwin.write(descriptor, base.advanced(by: written), raw.count - written)
                if result < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                if result == 0 { return false }
                written += result
            }
            return true
        }
    }
}
