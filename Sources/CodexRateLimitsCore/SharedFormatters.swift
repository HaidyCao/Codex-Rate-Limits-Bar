import Foundation

/// Per-thread cached Foundation formatters. Each thread owns its own formatter
/// instances via `Thread.current.threadDictionary`, avoiding lock contention
/// and repeated ICU initialization without sharing non-thread-safe formatters.
enum SharedFormatters {
    private static let isoPlainKey = "CodexRateLimitsCore.iso8601Plain"
    private static let isoFractionalKey = "CodexRateLimitsCore.iso8601Fractional"
    private static let localDateKey = "CodexRateLimitsCore.localDateFormatter"
    private static let usdKey = "CodexRateLimitsCore.usdFormatter"
    private static let creditKey = "CodexRateLimitsCore.creditFormatter"
    private static let integerKey = "CodexRateLimitsCore.integerFormatter"

    private static func threadObject<T: AnyObject>(forKey key: String, create: () -> T) -> T {
        let dictionary = Thread.current.threadDictionary
        if let existing = dictionary[key] as? T {
            return existing
        }
        let created = create()
        dictionary[key] = created
        return created
    }

    private static var isoPlain: ISO8601DateFormatter {
        threadObject(forKey: isoPlainKey) {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime]
            return formatter
        }
    }

    private static var isoFractional: ISO8601DateFormatter {
        threadObject(forKey: isoFractionalKey) {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return formatter
        }
    }

    static func iso8601String(from date: Date) -> String {
        isoPlain.string(from: date)
    }

    enum FastParseResult {
        case parsed(Date)
        case invalid
        case unsupported
    }

    static func parseISO8601(_ value: String?) -> Date? {
        guard let value, !value.isEmpty else { return nil }
        switch parseRFC3339Fast(value) {
        case .parsed(let date):
            return date
        case .invalid:
            return nil
        case .unsupported:
            return isoFractional.date(from: value) ?? isoPlain.date(from: value)
        }
    }

    /// Fast zero-allocation parser for standard RFC 3339 / ISO-8601 timestamps
    /// (`YYYY-MM-DDTHH:MM:SS[.fraction](Z|±HH:MM)`), falling back to Foundation
    /// `ISO8601DateFormatter` only for non-standard forms.
    static func parseRFC3339Fast(_ value: String) -> FastParseResult {
        value.utf8.withContiguousStorageIfAvailable { bytes -> FastParseResult in
            parseRFC3339Bytes(bytes)
        } ?? {
            let copied = Array(value.utf8)
            return copied.withUnsafeBufferPointer { parseRFC3339Bytes($0) }
        }()
    }

    private static func parseRFC3339Bytes(_ bytes: UnsafeBufferPointer<UInt8>) -> FastParseResult {
        let count = bytes.count
        guard count >= 20 else { return .unsupported }
        @inline(__always) func digit(_ index: Int) -> Int? {
            let b = bytes[index]
            guard b >= 0x30 && b <= 0x39 else { return nil }
            return Int(b - 0x30)
        }
        @inline(__always) func twoDigits(_ index: Int) -> Int? {
            guard let a = digit(index), let b = digit(index + 1) else { return nil }
            return a * 10 + b
        }
        @inline(__always) func fourDigits(_ index: Int) -> Int? {
            guard let a = twoDigits(index), let b = twoDigits(index + 2) else { return nil }
            return a * 100 + b
        }

        guard bytes[4] == 0x2D, bytes[7] == 0x2D,
              (bytes[10] == 0x54 || bytes[10] == 0x74),
              bytes[13] == 0x3A, bytes[16] == 0x3A,
              let year = fourDigits(0),
              let month = twoDigits(5),
              let day = twoDigits(8),
              let hour = twoDigits(11),
              let minute = twoDigits(14),
              let second = twoDigits(17)
        else { return .unsupported }

        if second == 60 { return .unsupported }
        guard (1...12).contains(month), day >= 1, hour < 24, minute < 60, second < 60 else {
            return .invalid
        }

        let maxDay: Int
        switch month {
        case 2:
            let leap = (year % 4 == 0 && year % 100 != 0) || (year % 400 == 0)
            maxDay = leap ? 29 : 28
        case 4, 6, 9, 11:
            maxDay = 30
        default:
            maxDay = 31
        }
        guard day <= maxDay else { return .invalid }

        var index = 19
        var fraction = 0.0
        if index < count, bytes[index] == 0x2E { // '.'
            index += 1
            let fracStart = index
            var scale = 0.1
            while index < count, let d = digit(index) {
                if scale >= 1e-9 {
                    fraction += Double(d) * scale
                    scale *= 0.1
                }
                index += 1
            }
            guard index > fracStart else { return .invalid }
        }

        guard index < count else { return .unsupported }
        let offsetSeconds: Int
        let tz = bytes[index]
        if tz == 0x5A || tz == 0x7A { // 'Z' or 'z'
            guard index + 1 == count else { return .unsupported }
            offsetSeconds = 0
        } else if tz == 0x2B || tz == 0x2D { // '+' or '-'
            let sign = tz == 0x2B ? 1 : -1
            index += 1
            let remaining = count - index
            if remaining == 5, bytes[index + 2] == 0x3A,
               let tzHour = twoDigits(index), let tzMinute = twoDigits(index + 3) {
                guard tzHour < 24, tzMinute < 60 else { return .invalid }
                offsetSeconds = sign * (tzHour * 3600 + tzMinute * 60)
            } else if remaining == 4,
                      let tzHour = twoDigits(index), let tzMinute = twoDigits(index + 2) {
                guard tzHour < 24, tzMinute < 60 else { return .invalid }
                offsetSeconds = sign * (tzHour * 3600 + tzMinute * 60)
            } else {
                return .unsupported
            }
        } else {
            return .unsupported
        }

        // Proleptic Gregorian civil date to Unix epoch days (Howard Hinnant algorithm).
        let y = year - (month <= 2 ? 1 : 0)
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        let days = era * 146_097 + doe - 719_468

        let wholeSeconds = days * 86_400 + hour * 3600 + minute * 60 + second - offsetSeconds
        return .parsed(Date(timeIntervalSince1970: Double(wholeSeconds) + fraction))
    }

    static func localDateString(_ date: Date, timeZone: TimeZone) -> String {
        let formatter = threadObject(forKey: localDateKey) {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd"
            return formatter
        }
        if formatter.timeZone != timeZone {
            formatter.timeZone = timeZone
        }
        return formatter.string(from: date)
    }

    static func usdString(from number: NSNumber) -> String? {
        let formatter = threadObject(forKey: usdKey) {
            let formatter = NumberFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.numberStyle = .decimal
            formatter.usesGroupingSeparator = true
            formatter.groupingSeparator = ","
            formatter.decimalSeparator = "."
            formatter.minimumFractionDigits = 2
            formatter.maximumFractionDigits = 2
            return formatter
        }
        return formatter.string(from: number)
    }

    static func creditString(from number: NSNumber) -> String? {
        let formatter = threadObject(forKey: creditKey) {
            let formatter = NumberFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.numberStyle = .decimal
            formatter.minimumFractionDigits = 0
            formatter.maximumFractionDigits = 2
            return formatter
        }
        return formatter.string(from: number)
    }

    static func integerString(from value: Int64) -> String? {
        let formatter = threadObject(forKey: integerKey) {
            let formatter = NumberFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.numberStyle = .decimal
            formatter.maximumFractionDigits = 0
            return formatter
        }
        return formatter.string(from: NSNumber(value: value))
    }

    static func decimalString(from value: Double, maximumFractionDigits: Int, locale: Locale) -> String? {
        let key = "CodexRateLimitsCore.decimal.\(locale.identifier).\(maximumFractionDigits)"
        let formatter = threadObject(forKey: key) {
            let formatter = NumberFormatter()
            formatter.locale = locale
            formatter.minimumFractionDigits = 0
            formatter.maximumFractionDigits = maximumFractionDigits
            formatter.numberStyle = .decimal
            formatter.roundingMode = .halfUp
            return formatter
        }
        return formatter.string(from: NSNumber(value: value))
    }
}
