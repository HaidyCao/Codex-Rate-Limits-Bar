import CryptoKit
import Darwin
import Foundation

struct UsageFileStamp: Codable, Equatable, Hashable {
    let identity: String
    let size: UInt64
    let modifiedAt: Date
    let changeSeconds: Int64
    let changeNanoseconds: Int64

    static func read(_ url: URL) -> UsageFileStamp? {
        var value = stat()
        guard stat(url.path, &value) == 0, value.st_mode & S_IFMT == S_IFREG else { return nil }
        return UsageFileStamp(identity: "\(value.st_dev):\(value.st_ino)", size: UInt64(max(0, value.st_size)),
                              modifiedAt: Date(timeIntervalSince1970: Double(value.st_mtimespec.tv_sec)
                                               + Double(value.st_mtimespec.tv_nsec) / 1_000_000_000),
                              changeSeconds: Int64(value.st_ctimespec.tv_sec), changeNanoseconds: Int64(value.st_ctimespec.tv_nsec))
    }
}

enum UsageFileIdentity {
    static func sessionID(at url: URL) throws -> String? {
        guard let payload = try sessionMetadata(at: url) else { return nil }
        let id = ((payload["id"] as? String) ?? (payload["session_id"] as? String))?.trimmingCharacters(in: .whitespacesAndNewlines)
        return id.flatMap { $0.isEmpty ? nil : $0 }
    }

    static func sessionMetadata(at url: URL) throws -> [String: Any]? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var line = Data()
        while line.count <= 8 * 1_048_576 {
            try RefreshWork.check()
            guard let chunk = try? handle.read(upToCount: 4096), !chunk.isEmpty else { return nil }
            var start = chunk.startIndex
            while let end = chunk[start...].firstIndex(of: 0x0A) {
                line.append(chunk[start..<end])
                guard line.count <= 8 * 1_048_576 else { return nil }
                start = chunk.index(after: end)
                if LocalUsageLog.isBlankLine(line) {
                    line.removeAll(keepingCapacity: true)
                    continue
                }
                guard let event = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
                      event["type"] as? String == "session_meta", let payload = event["payload"] as? [String: Any]
                else { return nil }
                return payload
            }
            line.append(chunk[start...])
        }
        return nil
    }

    static func prefixHasher(_ handle: FileHandle, count: UInt64) throws -> SHA256 {
        var buffer = Data()
        return try prefixHasher(handle, count: count, buffer: &buffer)
    }

    static func prefixHasher(_ handle: FileHandle, count: UInt64, buffer: inout Data) throws -> SHA256 {
        try handle.seek(toOffset: 0)
        var remaining = count
        var hasher = SHA256()
        let chunkSize = 1_048_576
        if remaining > 0, buffer.count < chunkSize {
            buffer = Data(count: chunkSize)
        }
        while remaining > 0 {
            try RefreshWork.check()
            let requestCount = min(chunkSize, Int(remaining))
            let bytesRead = buffer.withUnsafeMutableBytes { raw -> Int in
                guard let baseAddress = raw.baseAddress else { return 0 }
                var result: Int
                repeat { result = Darwin.read(handle.fileDescriptor, baseAddress, requestCount) } while result < 0 && errno == EINTR
                return result
            }
            guard bytesRead > 0 else {
                throw RuntimeError("Session file ended while verifying its cached prefix")
            }
            hasher.update(data: buffer.prefix(bytesRead))
            remaining -= UInt64(bytesRead)
        }
        return hasher
    }

    static func digest(_ hasher: SHA256) -> String {
        hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
