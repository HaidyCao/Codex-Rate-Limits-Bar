import Darwin
import Foundation

/// Shared append-only diagnostic logger with bounded size rotation.
/// Uses `O_APPEND` for multi-process safety and never propagates I/O errors.
public enum AppLog {
    static let defaultMaxBytes: UInt64 = 2 * 1_024 * 1_024
    private static let asyncQueue = DispatchQueue(label: "local.codex.rate-limits-bar.log", qos: .utility)

    public static var defaultLogURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library")
            .appendingPathComponent("Logs")
            .appendingPathComponent("Codex Rate Limits Bar.log")
    }

    public static func append(_ message: String) {
        append(message, to: defaultLogURL)
    }

    /// Dispatches file I/O off the main thread for UI callers.
    public static func appendAsync(_ message: String) {
        let url = defaultLogURL
        let now = Date()
        asyncQueue.async {
            append(message, to: url, timestamp: now)
        }
    }

    static func append(
        _ message: String,
        to logURL: URL,
        maxBytes: UInt64 = defaultMaxBytes,
        timestamp: Date = Date()
    ) {
        let line = "\(SharedFormatters.iso8601String(from: timestamp)) \(message)\n"
        guard let data = line.data(using: .utf8), !data.isEmpty else { return }

        do {
            try FileManager.default.createDirectory(
                at: logURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
        } catch {
            return
        }

        if maxBytes > 0 {
            var info = stat()
            if stat(logURL.path, &info) == 0,
               info.st_mode & S_IFMT == S_IFREG,
               UInt64(max(0, info.st_size)) >= maxBytes {
                let rotated = logURL.path + ".1"
                _ = Darwin.rename(logURL.path, rotated)
            }
        }

        let fd = Darwin.open(logURL.path, O_CREAT | O_WRONLY | O_APPEND | O_CLOEXEC, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { return }
        defer { Darwin.close(fd) }

        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var written = 0
            while written < raw.count {
                let result = Darwin.write(fd, base.advanced(by: written), raw.count - written)
                if result < 0 {
                    if errno == EINTR { continue }
                    break
                }
                if result == 0 { break }
                written += result
            }
        }
    }
}
