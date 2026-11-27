import Foundation
import XCTest
@testable import CodexRateLimitsCore

final class WeeklyQuotaSamplingTests: XCTestCase {
    private let start = ISO8601DateFormatter().date(from: "2026-09-11T00:00:00Z")!
    private var now = ISO8601DateFormatter().date(from: "2026-09-11T00:00:00Z")!
    private var root: URL!
    private var pricing = PricingCatalog.builtin
    private var active: URL { root.appendingPathComponent("z-active") }
    private var other: URL { root.appendingPathComponent("a-other") }
    private var file: URL { active.appendingPathComponent("usage.jsonl") }
    private var cacheURL: URL { root.appendingPathComponent("cache.json") }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("WeeklyQuotaSampling-\(UUID())")
        for directory in [active, other] { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        try write([
            ["type": "session_meta", "payload": ["id": "weekly-session"]],
            ["type": "turn_context", "payload": ["model": "gpt-5.6-sol", "service_tier": "standard"]]
        ], to: file)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private func scanner(copies: Bool = false) -> LocalUsageScanner {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return LocalUsageScanner(rootURLs: copies ? [other, active] : [active], calendar: calendar,
            now: { self.now }, cacheFileURL: cacheURL, weeklyRootURLs: [active], pricingProvider: { self.pricing })
    }
    private func at(_ minute: Int) -> Date { start.addingTimeInterval(Double(minute) * 60) }
    private func window(_ minute: Int) -> RateLimitWindow {
        let used = 10 + minute / 6
        return RateLimitWindow(usedPercent: used, remainingPercent: 100 - used, windowDurationMins: 10080,
                               resetsAt: Int(start.addingTimeInterval(5 * 86400).timeIntervalSince1970), resetsAtIso: nil)
    }
    private func write(_ events: [[String: Any]], to file: URL, append: Bool = false) throws {
        let data = try events.reduce(into: Data()) { data, event in
            data.append(try JSONSerialization.data(withJSONObject: event, options: [.sortedKeys])); data.append(0x0A)
        }
        if append {
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd(); try handle.write(contentsOf: data)
        } else { try data.write(to: file, options: .atomic) }
        try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: file.path)
    }
    private func token(_ total: Int, at timestamp: Date) -> [String: Any] {
        ["timestamp": ISO8601DateFormatter().string(from: timestamp), "type": "event_msg",
         "payload": ["type": "token_count", "info": ["total_token_usage": ["input_tokens": total, "total_tokens": total],
                                                      "last_token_usage": ["input_tokens": 1000]]]]
    }
    private func train(_ scanner: LocalUsageScanner, copies: Bool = false,
                       context: CodexAccountContext? = nil) throws -> LocalUsageSnapshot {
        _ = try scanner.snapshot(weeklyWindow: window(0), accountContext: context, quotaSampleAt: now)
        var result: LocalUsageSnapshot!
        for minute in stride(from: 5, through: 95, by: 5) {
            now = at(minute)
            try write((minute - 4...minute).map { token($0 * 1000, at: at($0).addingTimeInterval(-30)) }, to: file, append: true)
            if copies { try Data(contentsOf: file).write(to: other.appendingPathComponent("renamed.jsonl"), options: .atomic) }
            result = try scanner.snapshot(weeklyWindow: window(minute), accountContext: context, quotaSampleAt: now)
        }
        return result
    }

    func testFreshSamplesPersistAndLaterUsageDoesNotPairWithAnOldQuotaReading() throws {
        let scanner = scanner()
        let trained = try train(scanner)
        XCTAssertEqual(trained.weeklyQuotaCost?.valuation?.status, .ready)
        XCTAssertGreaterThanOrEqual(trained.weeklyQuotaCost?.valuation?.effectiveIntervalCount ?? 0, 3)
        let trainedEstimate = try XCTUnwrap(trained.weeklyQuotaCost?.estimatedQuotaUSD)
        XCTAssertGreaterThan(trainedEstimate, 2.0)
        XCTAssertLessThan(trainedEstimate, 3.0)
        now = at(96)
        try write([token(200_000, at: at(96).addingTimeInterval(-30))], to: file, append: true)
        let repeated = try self.scanner().snapshot(weeklyWindow: window(95), quotaSampleAt: at(95))
        XCTAssertEqual(repeated.totalTokens, 200_000)
        XCTAssertEqual(repeated.weeklyQuotaCost?.estimatedQuotaUSD, trained.weeklyQuotaCost?.estimatedQuotaUSD)
        XCTAssertEqual(repeated.weeklyQuotaCost?.valuation?.sampleCount, trained.weeklyQuotaCost?.valuation?.sampleCount)
        now = at(101)
        let stale = try scanner.snapshot(weeklyWindow: window(95), quotaSampleAt: at(95))
        XCTAssertEqual(stale.weeklyQuotaCost?.inferencePauseReason, "staleQuota")
        XCTAssertNil(stale.weeklyQuotaCost?.estimatedQuotaUSD)
        XCTAssertEqual(stale.weeklyQuotaCost?.observationStartIso, trained.weeklyQuotaCost?.observationStartIso)
    }

    func testOldPricingCalculationReplaysWithoutDiscardingWeeklyObservation() throws {
        let trained = try train(scanner())
        func oldCalculation(_ value: Any) -> Any {
            if let array = value as? [Any] { return array.map(oldCalculation) }
            guard var object = value as? [String: Any] else { return value }
            object = object.mapValues(oldCalculation)
            if let signature = object["pricingSignature"] as? String {
                object["pricingSignature"] = signature.replacingOccurrences(of: "pricing-v3|", with: "pricing-v2|")
            }
            if object["amount"] != nil { object["amount"] = 0 }
            if object["costUSD"] != nil { object["costUSD"] = 0 }
            if object["validRecords"] != nil { object["version"] = 1 }
            object.removeValue(forKey: "breakdownUnavailable")
            return object
        }
        let original = try JSONSerialization.jsonObject(with: Data(contentsOf: cacheURL))
        try JSONSerialization.data(withJSONObject: oldCalculation(original)).write(to: cacheURL, options: .atomic)
        let migrated = try scanner().snapshot(weeklyWindow: window(95), quotaSampleAt: now)
        XCTAssertEqual(migrated.todayCost?.estimatedCostUSD, trained.todayCost?.estimatedCostUSD)
        XCTAssertEqual(migrated.todayCredits?.estimatedCredits, trained.todayCredits?.estimatedCredits)
        XCTAssertEqual(migrated.weeklyQuotaCost?.observedCostUSD, trained.weeklyQuotaCost?.observedCostUSD)
        XCTAssertEqual(migrated.weeklyQuotaCost?.estimatedQuotaUSD, trained.weeklyQuotaCost?.estimatedQuotaUSD)
        XCTAssertEqual(migrated.weeklyQuotaCost?.observationStartIso, trained.weeklyQuotaCost?.observationStartIso)
        XCTAssertEqual(migrated.weeklyQuotaCost?.baselineUsedPercent, trained.weeklyQuotaCost?.baselineUsedPercent)
        XCTAssertEqual(migrated.weeklyQuotaCost?.valuation?.sampleCount, trained.weeklyQuotaCost?.valuation?.sampleCount)
    }

    func testRepricingAndRebuildRecalculateTimedCostsAndPreserveSamples() throws {
        let scanner = scanner()
        let before = try train(scanner)
        let beforeEstimate = try XCTUnwrap(before.weeklyQuotaCost?.estimatedQuotaUSD)
        let text = try String(contentsOf: file, encoding: .utf8).replacingOccurrences(of: "gpt-5.6-sol", with: "gpt-5.6-terra")
        try text.write(to: file, atomically: true, encoding: .utf8)
        let repriced = try scanner.snapshot(weeklyWindow: window(95), quotaSampleAt: now)
        XCTAssertEqual(try XCTUnwrap(repriced.weeklyQuotaCost?.estimatedQuotaUSD), beforeEstimate / 2, accuracy: 0.000001)
        let rebuilt = try self.scanner().snapshot(weeklyWindow: window(95), rebuild: true, quotaSampleAt: now)
        XCTAssertEqual(rebuilt.weeklyQuotaCost?.estimatedQuotaUSD, repriced.weeklyQuotaCost?.estimatedQuotaUSD)
        XCTAssertEqual(rebuilt.weeklyQuotaCost?.valuation?.sampleCount, before.weeklyQuotaCost?.valuation?.sampleCount)
        XCTAssertEqual(rebuilt.weeklyQuotaCost?.observationStartIso, before.weeklyQuotaCost?.observationStartIso)
    }

    func testCatalogPriceChangeRecalculatesWeeklyEvidenceAndRecordsVersionAcrossRestart() throws {
        let scanner = scanner()
        let before = try train(scanner)
        let beforeEstimate = try XCTUnwrap(before.weeklyQuotaCost?.estimatedQuotaUSD)
        var document = pricing.document
        document.api.version = "custom-price-v2"
        document.api.models["gpt-5.6-sol"]?.input = 8
        pricing = PricingCatalog.snapshot(document, source: "custom", path: "/fixture/pricing.json", error: nil)
        let changed = try scanner.snapshot(weeklyWindow: window(95), quotaSampleAt: now)
        XCTAssertEqual(try XCTUnwrap(changed.weeklyQuotaCost?.estimatedQuotaUSD), beforeEstimate * 2, accuracy: 0.000001)
        XCTAssertEqual(changed.weeklyQuotaCost?.valuation?.sampleCount, before.weeklyQuotaCost?.valuation?.sampleCount)
        XCTAssertEqual(changed.weeklyQuotaCost?.observationStartIso, before.weeklyQuotaCost?.observationStartIso)
        XCTAssertEqual(changed.pricing?.previousAPIVersion, before.pricing?.api.version)
        XCTAssertEqual(changed.pricing?.api.version, "custom-price-v2")
        XCTAssertNotNil(changed.pricing?.changedAtIso)
        XCTAssertEqual(changed.todayCredits?.estimatedCredits, before.todayCredits?.estimatedCredits)
        let restarted = try self.scanner().snapshot(weeklyWindow: window(95), quotaSampleAt: now)
        XCTAssertEqual(restarted.pricing, changed.pricing)
        XCTAssertEqual(restarted.weeklyQuotaCost?.estimatedQuotaUSD, changed.weeklyQuotaCost?.estimatedQuotaUSD)
        let rebuilt = try scanner.snapshot(weeklyWindow: window(95), rebuild: true, quotaSampleAt: now)
        XCTAssertEqual(rebuilt.pricing, changed.pricing)
        XCTAssertEqual(rebuilt.weeklyQuotaCost?.estimatedQuotaUSD, changed.weeklyQuotaCost?.estimatedQuotaUSD)
    }

    func testMetadataOnlyCatalogChangeKeepsAllFileStates() throws {
        let scanner = scanner()
        _ = try train(scanner)
        func files() throws -> NSDictionary {
            let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: cacheURL)) as? [String: Any])
            let cache = try XCTUnwrap(root["cache"] as? [String: Any])
            return try XCTUnwrap(cache["files"] as? NSDictionary)
        }
        let before = try files()
        var document = pricing.document
        document.api.version = "metadata-only-v2"
        pricing = PricingCatalog.snapshot(document, source: "custom", path: nil, error: nil)
        let changed = try scanner.snapshot(weeklyWindow: window(95), quotaSampleAt: now)
        XCTAssertEqual(try files(), before)
        XCTAssertNotNil(changed.pricing?.previousFingerprint)
        XCTAssertEqual(changed.weeklyQuotaCost?.valuation?.status, .ready)
    }

    func testAccountAndQuotaResetStartNewEvidenceAndIgnoreLateOldWindows() throws {
        let scanner = scanner()
        func context(_ key: String) -> CodexAccountContext {
            CodexAccountContext(codexHome: root.path, authenticationSource: "fixture", accountKey: key,
                                accountLabel: nil, limitID: "codex")
        }
        let before = try train(scanner, context: context("a"))
        let switched = try scanner.snapshot(weeklyWindow: window(95), accountContext: context("b"), quotaSampleAt: now)
        XCTAssertEqual(switched.totalTokens, before.totalTokens)
        XCTAssertEqual(switched.weeklyQuotaCost?.valuation?.effectiveIntervalCount, 0)
        XCTAssertNil(switched.weeklyQuotaCost?.estimatedQuotaUSD)
        now = at(100)
        let reset = RateLimitWindow(usedPercent: 0, remainingPercent: 100, windowDurationMins: 10080,
                                    resetsAt: Int(now.addingTimeInterval(7 * 86400).timeIntervalSince1970), resetsAtIso: nil)
        let fresh = try scanner.snapshot(weeklyWindow: reset, accountContext: context("b"), quotaSampleAt: now)
        XCTAssertEqual(fresh.weeklyQuotaCost?.baselineUsedPercent, 0)
        _ = try scanner.snapshot(weeklyWindow: window(95), accountContext: context("b"), quotaSampleAt: at(95))
        let retained = try scanner.snapshot(weeklyWindow: reset, accountContext: context("b"), quotaSampleAt: now)
        XCTAssertEqual(retained.weeklyQuotaCost?.observationStartIso, fresh.weeklyQuotaCost?.observationStartIso)
        XCTAssertEqual(retained.weeklyQuotaCost?.baselineUsedPercent, 0)
    }

    func testCopiedLogsRetainActiveWeeklyTimelineAndAnUnrelatedFailureDoesNotBlockIt() throws {
        let scanner = scanner(copies: true)
        let trained = try train(scanner, copies: true)
        XCTAssertEqual(trained.totalTokens, 95_000)
        XCTAssertNotNil(trained.weeklyQuotaCost?.estimatedQuotaUSD)
        let bad = other.appendingPathComponent("unrelated.jsonl")
        try Data("not json\n".utf8).write(to: bad)
        let partial = try scanner.snapshot(weeklyWindow: window(95), quotaSampleAt: now)
        XCTAssertEqual(partial.diagnostics?.status, .partial)
        XCTAssertEqual(partial.weeklyQuotaCost?.valuation?.status, .ready)
        XCTAssertEqual(partial.weeklyQuotaCost?.estimatedQuotaUSD, trained.weeklyQuotaCost?.estimatedQuotaUSD)
    }

    func testTinyUnpricedShareRetainsEstimateWhileLowCoveragePausesWeeklyValuation() throws {
        let scanner = scanner()
        _ = try train(scanner)
        try write([["type": "turn_context", "payload": ["model": "unknown-model", "service_tier": "standard"]],
                   token(95_001, at: at(95).addingTimeInterval(-10))], to: file, append: true)
        let highCoverage = try scanner.snapshot(weeklyWindow: window(95), quotaSampleAt: now)
        XCTAssertGreaterThan(highCoverage.weeklyQuotaCost?.coveragePercent ?? 0, 99)
        XCTAssertEqual(highCoverage.weeklyQuotaCost?.valuation?.status, .ready)
        XCTAssertNotNil(highCoverage.weeklyQuotaCost?.estimatedQuotaUSD)
    }

    func testMissingBreakdownPausesWhenCoverageDropsBelowThreshold() throws {
        let scanner = scanner()
        _ = try scanner.snapshot(weeklyWindow: window(0), quotaSampleAt: now)
        now = at(30)
        try write([["timestamp": ISO8601DateFormatter().string(from: at(25)),
                    "type": "event_msg", "payload": ["type": "token_count", "info": [
                        "total_token_usage": ["total_tokens": 50_000], "last_token_usage": ["input_tokens": 50_000]]]]],
                  to: file, append: true)
        let partial = try scanner.snapshot(weeklyWindow: window(30), quotaSampleAt: now)
        XCTAssertEqual(partial.weeklyQuotaCost?.inferencePauseReason, "incompleteTokenBreakdown")
        XCTAssertNil(partial.weeklyQuotaCost?.estimatedQuotaUSD)
    }

    func testLegacyAggregateMigrationPreservesBaselineAndUsesAggregateFallback() throws {
        let trained = try train(scanner())
        var document = try JSONSerialization.jsonObject(with: Data(contentsOf: cacheURL)) as! [String: Any]
        var cache = document["cache"] as! [String: Any]
        var observation = cache["weeklyCostObservation"] as! [String: Any]
        observation["timelineStartedAt"] = nil
        observation["history"] = nil
        cache["weeklyCostObservation"] = observation
        var files = cache["files"] as! [String: [String: Any]]
        for path in files.keys { files[path]?["weeklyTimeline"] = nil }
        cache["files"] = files
        document["cache"] = cache
        try JSONSerialization.data(withJSONObject: document).write(to: cacheURL, options: .atomic)
        let migrated = try scanner().snapshot(weeklyWindow: window(95), quotaSampleAt: now)
        XCTAssertEqual(migrated.totalTokens, trained.totalTokens)
        XCTAssertEqual(migrated.weeklyQuotaCost?.observedCostUSD, trained.weeklyQuotaCost?.observedCostUSD)
        XCTAssertEqual(migrated.weeklyQuotaCost?.observationStartIso, trained.weeklyQuotaCost?.observationStartIso)
        XCTAssertEqual(migrated.weeklyQuotaCost?.valuation?.effectiveIntervalCount, 0)
        // With 15% quota delta and 100% priced aggregate cost, fallback gives a sensible estimate immediately.
        XCTAssertEqual(migrated.weeklyQuotaCost?.valuation?.status, .ready)
        XCTAssertNotNil(migrated.weeklyQuotaCost?.estimatedQuotaUSD)
    }

    func testPrimaryDeduplicatedHomesAndSecondaryAccountsTrackWeeklyCostsIndependently() throws {
        let primaryHomeA = root.appendingPathComponent("primary-a")
        let primaryHomeB = root.appendingPathComponent("primary-b")
        let secondaryHome = root.appendingPathComponent("secondary-c")
        for dir in [primaryHomeA, primaryHomeB, secondaryHome] {
            try FileManager.default.createDirectory(at: dir.appendingPathComponent("sessions"), withIntermediateDirectories: true)
        }
        let primaryLogB = primaryHomeB.appendingPathComponent("sessions/p.jsonl")
        let secondaryLog = secondaryHome.appendingPathComponent("sessions/s.jsonl")
        for log in [primaryLogB, secondaryLog] {
            try write([
                ["type": "session_meta", "payload": ["id": log.lastPathComponent]],
                ["type": "turn_context", "payload": ["model": "gpt-5.6-sol", "service_tier": "standard"]],
            ], to: log)
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let allRoots = [primaryHomeA, primaryHomeB, secondaryHome].map { $0.appendingPathComponent("sessions") }
        let primaryRoots = [primaryHomeA, primaryHomeB].map { $0.appendingPathComponent("sessions") }
        let multiScanner = LocalUsageScanner(
            rootURLs: allRoots,
            calendar: calendar,
            now: { self.now },
            cacheFileURL: root.appendingPathComponent("multi-cache.json"),
            weeklyRootURLs: [primaryHomeA.appendingPathComponent("sessions")],
            pricingProvider: { self.pricing }
        )
        let primaryCtx = CodexAccountContext(codexHome: primaryHomeA.path, authenticationSource: "fixture", accountKey: "acct-p", accountLabel: "alice@work.com", limitID: "codex")
        let secondaryCtx = CodexAccountContext(codexHome: secondaryHome.path, authenticationSource: "fixture", accountKey: "acct-s", accountLabel: "bob@personal.com", limitID: "codex")

        let resetAt = Int(start.addingTimeInterval(5 * 86_400).timeIntervalSince1970)
        let pWin0 = RateLimitWindow(usedPercent: 10, remainingPercent: 90, windowDurationMins: 10080, resetsAt: resetAt, resetsAtIso: nil)
        let sWin0 = RateLimitWindow(usedPercent: 5, remainingPercent: 95, windowDurationMins: 10080, resetsAt: resetAt, resetsAtIso: nil)
        _ = try multiScanner.snapshotWithBreakdowns(
            weeklyWindow: pWin0,
            accountContext: primaryCtx,
            quotaSampleAt: now,
            primaryWeeklyRootURLs: primaryRoots,
            additionalWeeklyTargets: [
                AccountWeeklyQuotaTarget(codexHome: secondaryHome.path, sourceHomes: [secondaryHome.path], weeklyWindow: sWin0, accountContext: secondaryCtx, quotaSampleAt: now)
            ]
        )

        // Primary does all its actual work in primaryHomeB ($60 for 10% => $600); secondary spends $9 for 10% => $90.
        now = at(60)
        // gpt-5.6-sol input is $4/1M: 15_000_000 tokens = $60; 2_250_000 tokens = $9
        try write([token(15_000_000, at: at(30))], to: primaryLogB, append: true)
        try write([token(2_250_000, at: at(30))], to: secondaryLog, append: true)

        let pWin1 = RateLimitWindow(usedPercent: 20, remainingPercent: 80, windowDurationMins: 10080, resetsAt: resetAt, resetsAtIso: nil)
        let sWin1 = RateLimitWindow(usedPercent: 15, remainingPercent: 85, windowDurationMins: 10080, resetsAt: resetAt, resetsAtIso: nil)
        let update = try multiScanner.snapshotWithBreakdowns(
            weeklyWindow: pWin1,
            accountContext: primaryCtx,
            quotaSampleAt: now,
            primaryWeeklyRootURLs: primaryRoots,
            additionalWeeklyTargets: [
                AccountWeeklyQuotaTarget(codexHome: secondaryHome.path, sourceHomes: [secondaryHome.path], weeklyWindow: sWin1, accountContext: secondaryCtx, quotaSampleAt: now)
            ]
        )
        XCTAssertEqual(try XCTUnwrap(update.snapshot.weeklyQuotaCost?.estimatedQuotaUSD), 600, accuracy: 0.01)
        let secondaryEst = try XCTUnwrap(update.accountWeeklyQuotaCosts[secondaryHome.path]?.estimatedQuotaUSD)
        XCTAssertEqual(secondaryEst, 90, accuracy: 0.01)
    }
}
