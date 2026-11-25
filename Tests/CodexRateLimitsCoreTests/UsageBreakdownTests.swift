import Foundation
import XCTest
@testable import CodexRateLimitsCore

final class UsageBreakdownTests: XCTestCase {
    private var home: URL!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("UsageBreakdownTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    private func makeProfile(_ name: String) throws -> URL {
        let dir = home.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("sessions"), withIntermediateDirectories: true)
        try Data("".utf8).write(to: dir.appendingPathComponent("config.toml"))
        return dir
    }

    private func writeSession(_ folder: URL, id: String, model: String, tier: String = "standard", input: Int, cached: Int = 0, output: Int = 0, at date: Date) throws {
        let total = input + output
        let records: [[String: Any]] = [
            ["type": "session_meta", "payload": ["id": id]],
            ["type": "turn_context", "payload": ["model": model, "service_tier": tier]],
            [
                "type": "event_msg",
                "timestamp": ISO8601DateFormatter().string(from: date),
                "payload": [
                    "type": "token_count",
                    "info": [
                        "total_token_usage": [
                            "input_tokens": input,
                            "cached_input_tokens": cached,
                            "output_tokens": output,
                            "total_tokens": total,
                        ],
                        "last_token_usage": [
                            "input_tokens": input,
                            "cached_input_tokens": cached,
                            "output_tokens": output,
                            "total_tokens": total,
                        ],
                    ],
                ],
            ],
        ]
        var raw = Data()
        for record in records {
            raw.append(try JSONSerialization.data(withJSONObject: record))
            raw.append(10)
        }
        let file = folder.appendingPathComponent("sessions/\(id).jsonl")
        try raw.write(to: file)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
    }

    func testSelectedSessionProducesPerHomeBreakdownsMatchingCombinedTotals() throws {
        let primary = try makeProfile(".codex")
        let secondary = try makeProfile(".codex-2")
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!

        try writeSession(primary, id: "s1", model: "gpt-6.2-sol", tier: "standard", input: 1000, cached: 400, output: 200, at: date)
        try writeSession(primary, id: "s2", model: "gpt-6.1-sol", tier: "standard", input: 500, cached: 0, output: 100, at: date)
        try writeSession(secondary, id: "s3", model: "gpt-6.1-sol", tier: "fast", input: 800, cached: 200, output: 200, at: date)
        try writeSession(secondary, id: "s4", model: "private-unpriced-model", tier: "standard", input: 300, cached: 0, output: 100, at: date)

        let selection = CodexHomeSelection(activeHome: primary, localHomes: [primary, secondary])
        let session = SelectedCodexSession(
            selection: selection,
            environment: [:],
            home: home,
            monitor: QuotaMonitor(fileURL: home.appendingPathComponent("history.json")),
            now: { date },
            calendar: calendar
        )
        let request = LocalUsageRequest(weeklyWindow: nil, accountContext: nil, quotaSampleAt: nil, rebuild: false)
        let update = try session.localWithBreakdowns(request, cancellation: RefreshCancellation(deadline: .distantFuture))

        XCTAssertEqual(update.homeBreakdowns.count, 2)
        let primaryPath = CodexPaths.canonical(primary).path
        let secondaryPath = CodexPaths.canonical(secondary).path
        let firstHome = try XCTUnwrap(update.homeBreakdowns.first { $0.codexHome == primaryPath })
        let secondHome = try XCTUnwrap(update.homeBreakdowns.first { $0.codexHome == secondaryPath })

        XCTAssertEqual(firstHome.totalTokens, 1_800)
        XCTAssertEqual(firstHome.models.map(\.model), ["gpt-6.2-sol", "gpt-6.1-sol"])
        XCTAssertEqual(secondHome.totalTokens, 1_400)
        XCTAssertEqual(secondHome.models.map(\.model), ["gpt-6.1-sol", "private-unpriced-model"])
        XCTAssertEqual(firstHome.totalTokens + secondHome.totalTokens, update.snapshot.totalTokens)

        let unpricedModel = try XCTUnwrap(secondHome.models.first { $0.model == "private-unpriced-model" })
        XCTAssertNil(unpricedModel.estimatedCostUSD)
        XCTAssertNil(unpricedModel.estimatedCredits)
        XCTAssertEqual(unpricedModel.apiUnpricedTokens, 400)
        XCTAssertEqual(unpricedModel.creditUnpricedTokens, 400)

        let combinedCost = (firstHome.estimatedCostUSD ?? 0) + (secondHome.estimatedCostUSD ?? 0)
        XCTAssertEqual(combinedCost, try XCTUnwrap(update.snapshot.todayCost?.estimatedCostUSD), accuracy: 1e-12)
        let combinedCredits = (firstHome.estimatedCredits ?? 0) + (secondHome.estimatedCredits ?? 0)
        XCTAssertEqual(combinedCredits, try XCTUnwrap(update.snapshot.todayCredits?.estimatedCredits), accuracy: 1e-12)
    }

    func testAccountBreakdownMergesDeduplicatedHomesAndPreservesFreeSafetyChecks() {
        let primaryHome = "/Users/fixture/.codex"
        let cliHome = "/Users/fixture/.codex-cli"
        let bobHome = "/Users/fixture/.codex-2"
        let archiveHome = "/Users/fixture/.codex-archive"

        let aliceCtx = CodexAccountContext(codexHome: primaryHome, authenticationSource: "\(primaryHome)/auth.json", accountKey: "k-a", accountLabel: "alice@work.com", limitID: "codex")
        let bobCtx = CodexAccountContext(codexHome: bobHome, authenticationSource: "\(bobHome)/auth.json", accountKey: "k-b", accountLabel: "bob@personal.com", limitID: "codex")

        let accounts = [
            AccountQuotaSnapshot(codexHome: primaryHome, sourceHomes: [primaryHome, cliHome], isPrimary: true, accountContext: aliceCtx, planType: "pro", weeklyWindow: nil, credits: nil, resetCredits: nil, quotaFreshness: nil, creditsFreshness: nil, resetCreditsFreshness: nil, error: nil),
            AccountQuotaSnapshot(codexHome: bobHome, sourceHomes: [bobHome], isPrimary: false, accountContext: bobCtx, planType: "plus", weeklyWindow: nil, credits: nil, resetCredits: nil, quotaFreshness: nil, creditsFreshness: nil, resetCreditsFreshness: nil, error: nil),
        ]

        let modelSol1 = UsageModelBreakdown(model: "gpt-6.1-sol", canonicalModel: "gpt-6.1-sol", inputTokens: 600, cachedInputTokens: 200, cacheWriteInputTokens: 0, outputTokens: 400, totalTokens: 1_000, estimatedCostUSD: 0.10, apiPricedTokens: 1_000, apiUnpricedTokens: 0, apiNotApplicableTokens: 0, estimatedCredits: 2.5, creditPricedTokens: 1_000, creditUnpricedTokens: 0, creditExemptTokens: 0)
        let modelSol2 = UsageModelBreakdown(model: "gpt-6.1-sol", canonicalModel: "gpt-6.1-sol", inputTokens: 300, cachedInputTokens: 100, cacheWriteInputTokens: 0, outputTokens: 200, totalTokens: 500, estimatedCostUSD: 0.05, apiPricedTokens: 500, apiUnpricedTokens: 0, apiNotApplicableTokens: 0, estimatedCredits: 1.25, creditPricedTokens: 500, creditUnpricedTokens: 0, creditExemptTokens: 0)
        let freeSafety = UsageModelBreakdown(model: "codex-auto-review", canonicalModel: nil, inputTokens: 400, cachedInputTokens: 0, cacheWriteInputTokens: 0, outputTokens: 100, totalTokens: 500, estimatedCostUSD: nil, apiPricedTokens: 0, apiUnpricedTokens: 0, apiNotApplicableTokens: 500, estimatedCredits: 0, creditPricedTokens: 500, creditUnpricedTokens: 0, creditExemptTokens: 500)

        let breakdowns = [
            HomeUsageBreakdown(codexHome: primaryHome, totalTokens: 1_500, inputTokens: 1_000, cachedInputTokens: 200, cacheWriteInputTokens: 0, outputTokens: 500, eventCount: 3, hasIncompleteBreakdown: false, estimatedCostUSD: 0.10, apiCoveragePercent: 100, apiPricedTokens: 1_000, apiUnpricedTokens: 0, apiNotApplicableTokens: 500, estimatedCredits: 2.5, creditCoveragePercent: 100, creditPricedTokens: 1_500, creditUnpricedTokens: 0, creditExemptTokens: 500, models: [modelSol1, freeSafety]),
            HomeUsageBreakdown(codexHome: cliHome, totalTokens: 500, inputTokens: 300, cachedInputTokens: 100, cacheWriteInputTokens: 0, outputTokens: 200, eventCount: 1, hasIncompleteBreakdown: false, estimatedCostUSD: 0.05, apiCoveragePercent: 100, apiPricedTokens: 500, apiUnpricedTokens: 0, apiNotApplicableTokens: 0, estimatedCredits: 1.25, creditCoveragePercent: 100, creditPricedTokens: 500, creditUnpricedTokens: 0, creditExemptTokens: 0, models: [modelSol2]),
            HomeUsageBreakdown(codexHome: archiveHome, totalTokens: 200, inputTokens: 150, cachedInputTokens: 50, cacheWriteInputTokens: 0, outputTokens: 50, eventCount: 1, hasIncompleteBreakdown: false, estimatedCostUSD: 0.02, apiCoveragePercent: 100, apiPricedTokens: 200, apiUnpricedTokens: 0, apiNotApplicableTokens: 0, estimatedCredits: 0.5, creditCoveragePercent: 100, creditPricedTokens: 200, creditUnpricedTokens: 0, creditExemptTokens: 0, models: [
                UsageModelBreakdown(model: "gpt-6.2-astra", canonicalModel: "gpt-6.2-astra", inputTokens: 150, cachedInputTokens: 50, cacheWriteInputTokens: 0, outputTokens: 50, totalTokens: 200, estimatedCostUSD: 0.02, apiPricedTokens: 200, apiUnpricedTokens: 0, apiNotApplicableTokens: 0, estimatedCredits: 0.5, creditPricedTokens: 200, creditUnpricedTokens: 0, creditExemptTokens: 0)
            ]),
        ]

        let report = AccountUsageBreakdownBuilder.build(
            accounts: accounts,
            homeBreakdowns: breakdowns,
            localUsage: nil,
            home: URL(fileURLWithPath: "/Users/fixture")
        )

        // Alice merges primaryHome + cliHome; Bob has 0 tokens; archiveHome stays accounted for.
        XCTAssertEqual(report.accounts.count, 3)
        XCTAssertEqual(report.accounts[0].title, "alice@work.com")
        XCTAssertEqual(report.accounts[0].totalTokens, 2_000)
        XCTAssertEqual(report.accounts[0].estimatedCostUSD ?? -1, 0.15, accuracy: 1e-12)
        XCTAssertEqual(report.accounts[0].estimatedCredits ?? -1, 3.75, accuracy: 1e-12)
        XCTAssertEqual(report.accounts[0].models.count, 2)
        XCTAssertEqual(report.accounts[0].models[0].model, "gpt-6.1-sol")
        XCTAssertEqual(report.accounts[0].models[0].totalTokens, 1_500)
        XCTAssertTrue(report.accounts[0].models[1].isFreeSafetyCheck)

        XCTAssertEqual(report.accounts[1].title, "bob@personal.com")
        XCTAssertEqual(report.accounts[1].totalTokens, 0)

        XCTAssertEqual(report.accounts[2].title, "~/.codex-archive")
        XCTAssertEqual(report.accounts[2].totalTokens, 200)

        XCTAssertEqual(report.all.totalTokens, 2_200)
        XCTAssertEqual(report.all.estimatedCostUSD ?? -1, 0.17, accuracy: 1e-12)
        XCTAssertEqual(report.all.estimatedCredits ?? -1, 4.25, accuracy: 1e-12)
        XCTAssertEqual(report.all.models.map(\.model), ["gpt-6.1-sol", "codex-auto-review", "gpt-6.2-astra"])
    }
}
