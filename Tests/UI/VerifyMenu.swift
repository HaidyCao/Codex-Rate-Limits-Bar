import AppKit
import CodexRateLimitsCore
import Foundation

@main struct VerifyMenu {
    @MainActor static func main() {
        do { try verify() }
        catch {
            try? FileHandle.standardError.write(contentsOf: Data("AppKit verification failed: \(error)\n".utf8))
            exit(1)
        }
    }

    @MainActor private static func verify() throws {
        guard CommandLine.arguments.count >= 3 else { throw RuntimeError("usage: VerifyMenu FIXTURES OUTPUT [-AppleLanguages (LANG)] [--localized]") }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let fixtures = URL(fileURLWithPath: CommandLine.arguments[1])
        let output = URL(fileURLWithPath: CommandLine.arguments[2])
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        var scenarios = 0
        let pricingAmounts: [String: (api: Double, credits: Double)] = [
            "gpt61-standard": (0.098, 2.45), "gpt61-fast": (0.098, 4.90),
            "sol-fast": (0.106, 5.30), "astra-ultrafast": (0.53, 79.50)
        ]
        let localized = CommandLine.arguments.contains("--localized")
        let contractNames = ["contract-observed", "contract-modes", "contract-pro-no-five-hour", "contract-weekly-only",
                             "contract-credits-only", "contract-api-key", "contract-unknown-plan", "contract-codex-map", "contract-api-key-error"]
        let reviewNames = ["auto-review-free", "auto-review-unverified", "auto-review-mixed"]
        let names = localized ? ["pricing-reasons", "pricing-config-error", "credit-writes"]
            + reviewNames : ["complete", "unknown", "missing-breakdown", "weekly-breakdown", "missing-percent", "invalid-numbers", "partial", "unavailable", "failure", "cache-pending", "partial-cache-pending", "unsupported-mode", "credit-writes", "credit-long-context", "cyber-long-context", "pricing-reasons", "pricing-config-error"] + pricingAmounts.keys.sorted() + contractNames + reviewNames
        for name in names {
            var data = try Data(contentsOf: fixtures.appendingPathComponent("\(name).json"))
            if localized {
                // Older snapshots can omit display strings; render fallbacks in
                // the current process locale while keeping all raw counters.
                var object = try withoutDisplayText(JSONSerialization.jsonObject(with: data)) as! [String: Any]
                // Reset-coupon views consume server-normalized display labels.
                // Re-localize this known fixture rather than dropping its count.
                if var reset = object["resetCredits"] as? [String: Any] {
                    try require(reset["availableCount"] as? Int == 3 && reset["detailsAvailable"] as? Bool == false,
                                "Unexpected localized reset-coupon fixture")
                    reset["display"] = ["summaryLabel": AppText.availableCount(3),
                                        "detailLabels": [AppText.resetCreditDetailsUnavailable]]
                    object["resetCredits"] = reset
                }
                data = try JSONSerialization.data(withJSONObject: object)
            }
            let payload = try JSONDecoder().decode(RateLimitPayload.self, from: data)
            guard let local = payload.localUsage, let freshness = payload.refresh else { throw RuntimeError("Missing shared snapshot: \(name)") }
            // Independent fixture expectations supplement GUI/CLI/MCP parity.
            if name == "complete" {
                try require(local.totalTokens == 1000 && local.todayCost?.estimatedCostUSD == 0.004 && local.todayCredits?.estimatedCredits == 0.1, "Unexpected fixture amounts")
            }
            if let expected = pricingAmounts[name] {
                try require(local.totalTokens == 105_000
                            && abs((local.todayCost?.estimatedCostUSD ?? -1) - expected.api) < 1e-12
                            && abs((local.todayCredits?.estimatedCredits ?? -1) - expected.credits) < 1e-12
                            && local.unpricedUsage?.isEmpty == true, "Unexpected current-rate amounts: \(name)")
            }
            if name.hasPrefix("contract-") {
                let observed = name == "contract-observed"
                try require(local.totalTokens == (observed ? 245_087 : 735_000)
                            && abs((local.todayCost?.estimatedCostUSD ?? -1) - (observed ? 0.30183598 : 0.9353)) < 1e-12
                            && abs((local.todayCredits?.estimatedCredits ?? -1) - (observed ? 7.5458995 : 92.415)) < 1e-12,
                            "Client contract lost independent local amounts: \(name)")
                try require(local.billingAssumptions?.missingServiceTierTokens == (observed ? 245_087 : 105_000)
                            && local.todayCost?.unpricedTokens == (observed ? 0 : 105_000)
                            && local.todayCredits?.unpricedTokens == (observed ? 0 : 210_000),
                            "Client contract lost assumptions or unpriced coverage: \(name)")
                if ["contract-credits-only", "contract-api-key", "contract-unknown-plan", "contract-api-key-error"].contains(name) {
                    try require(payload.selectedRateLimit?.weeklyWindow == nil && local.weeklyQuotaCost == nil,
                                "A plan name invented a weekly quota: \(name)")
                    try require(freshness.quota.status == (name == "contract-api-key-error" ? .failed : .unavailable),
                                "Unavailable and failed quota were conflated: \(name)")
                    try require(local.display?.weeklyQuotaCostLabel == nil
                                && AppText.weeklyQuotaEstimatedCost(nil) == "Weekly quota value unavailable",
                                "Missing weekly data was presented as an active calculation: \(name)")
                }
                if name == "contract-pro-no-five-hour" {
                    try require(payload.selectedRateLimit?.primary == nil
                                && payload.selectedRateLimit?.weeklyWindow?.remainingPercent == 70,
                                "Pro's absent short window changed the returned weekly quota")
                }
                if name == "contract-credits-only" {
                    try require(payload.selectedRateLimit?.credits?.balance == "0" && freshness.credits.status == .success,
                                "Confirmed zero balance became unavailable")
                }
            }
            let rate = RateLimitsMenuView(frame: NSRect(x: 0, y: 0, width: 440, height: 180))
            let usage = LocalUsageMenuView(frame: NSRect(x: 0, y: 0, width: 440, height: LocalUsageMenuView.height(for: nil, freshness: nil)))
            let primaryAccount = AccountQuotaSnapshot(
                codexHome: payload.accountContext?.codexHome ?? "",
                sourceHomes: payload.accountContext.map { [$0.codexHome] } ?? [],
                isPrimary: true,
                accountContext: payload.accountContext,
                weeklyWindow: payload.selectedRateLimit?.weeklyWindow,
                credits: payload.selectedRateLimit?.credits,
                resetCredits: payload.resetCredits,
                quotaFreshness: freshness.quota,
                creditsFreshness: freshness.credits,
                resetCreditsFreshness: freshness.resetCredits,
                error: freshness.quota.error
            )
            rate.update(AccountCardConfiguration(
                account: primaryAccount,
                showPrimaryBadge: false,
                forecast: nil,
                weeklyQuotaCost: local.weeklyQuotaCost,
                localUsageStale: freshness.localUsage.isStale,
                fullRefreshSnapshot: freshness
            ))
            usage.update(local, freshness: freshness.localUsage)
            let localText = tooltips(usage)
            try require(localText.contains(AppText.pricingBasisDetails), "GUI lost valuation basis/scope: \(name)")
            if reviewNames.contains(name) {
                guard let review = local.autoReviewUsage, let summary = AppText.autoReviewSummary(review),
                      let details = AppText.autoReviewDetails(review) else { throw RuntimeError("Missing safety-check details") }
                try require(localText.contains(summary) && localText.contains(details), "GUI lost safety-check policy/details: \(name)")
                let width = (summary as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 10.5)]).width
                try require(width <= 384, "Safety-check summary truncates: \(summary)")
                if name == "auto-review-free" {
                    try require(local.totalTokens == 1000 && local.todayCredits?.estimatedCredits == 0
                                && local.todayCost?.estimatedCostUSD == nil && local.todayCost?.notApplicableTokens == 1000,
                                "GUI invented an API zero price or lost free tokens")
                    try require(localText.contains("API N/A") && (local.unpricedUsage ?? []).isEmpty,
                                "Free safety checks became unknown models")
                } else if name == "auto-review-unverified" {
                    try require(review.freeTokens == 0 && review.unverifiedTokens == 1000
                                && local.todayCredits?.estimatedCredits == nil,
                                "Unverified safety checks became free")
                } else {
                    try require(local.totalTokens == 1400 && review.freeTokens == 300 && review.unverifiedTokens == 100
                                && local.todayCost?.notApplicableTokens == 300 && local.todayCredits?.exemptTokens == 300,
                                "GUI lost mixed safety-check scope")
                }
            }
            if let summary = AppText.unpricedSummary(local.unpricedUsage) {
                try require(localText.contains(summary), "GUI lost the unpriced summary")
                let width = (summary as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 10.5)]).width
                try require(width <= 384, "Unpriced summary truncates: \(summary)")
            }
            for label in [local.display?.estimatedCreditsLabel, local.display?.scanStatusLabel] {
                if let label { try require(localText.contains(label), "GUI lost a shared local display label: \(name): \(label)") }
            }
            if name == "unknown" { try require(localText.contains("Raw-Private-Model"), "GUI lost the raw unknown model") }
            if name == "pricing-reasons" || name == "pricing-config-error" {
                try require(local.totalTokens == 1000 && local.todayCost?.coveragePercent == 90
                            && local.todayCredits?.coveragePercent == 40, "GUI mixed independent valuation coverage")
                try require(localText.contains("ultrafast") && localText.contains("300 tokens (30.00%)")
                            && localText.contains(AppText.unpricedReason("unverifiedCacheWrite")), "GUI lost reason details")
                if name == "pricing-config-error" {
                    try require(localText.contains(AppText.pricingConfigurationWarning)
                                && localText.contains(AppText.scanStatus(local.diagnostics)), "Configuration and read errors were conflated")
                }
            }
            if name == "unsupported-mode" {
                try require(local.todayCost?.coveragePercent == 100 && local.todayCredits?.coveragePercent == 0,
                            "Unsupported credit mode changed API coverage")
                try require(localText.contains("ultrafast") && localText.contains("gpt-6.1-sol"),
                            "GUI lost the unsupported model/mode details")
            }
            if name == "missing-breakdown" {
                try require(local.todayCost?.estimatedCostUSD == nil && local.todayCredits?.estimatedCredits == nil,
                            "Incomplete token breakdown became free usage")
                try require(localText.contains(AppText.unpricedUsageDetails(local.unpricedUsage) ?? "missing details"),
                            "GUI lost incomplete-breakdown details")
            }
            if ["credit-writes", "credit-long-context", "cyber-long-context"].contains(name) {
                try require(local.todayCost?.coveragePercent == 100 && local.todayCredits?.estimatedCredits == nil,
                            "Unverified credits changed API coverage or became zero cost")
                let reason = name == "credit-long-context" ? "unsupportedContext" : "unverifiedCacheWrite"
                try require(local.unpricedUsage?.first?.reason == reason
                            && localText.contains(AppText.unpricedUsageDetails(local.unpricedUsage) ?? "missing details"),
                            "GUI lost the unverified credit accounting reason")
            }
            if name == "cyber-long-context" {
                try require(local.totalTokens == 277_001
                            && abs((local.todayCost?.estimatedCostUSD ?? -1) - 5.687525) < 1e-12
                            && local.todayCost?.unpricedTokens == 0
                            && local.todayCredits?.unpricedTokens == 277_001
                            && localText.contains("gpt-daybreak-red-latest"),
                            "GUI lost the Cyber long-context estimate or historical alias")
            }
            if name == "weekly-breakdown" {
                try require(local.weeklyQuotaCost?.valuation?.reason == "incompleteTokenBreakdown",
                            "Weekly pause lost its actual reason")
                try require(tooltips(rate).contains(AppText.incompleteTokenBreakdown),
                            "Weekly GUI mislabels incomplete counters as unknown API prices")
            }
            if name == "missing-percent" || name == "invalid-numbers" {
                try require(payload.selectedRateLimit?.weeklyWindow == nil && freshness.quota.status == .unavailable,
                            "Invalid percentage became a valid quota")
            }
            if name.contains("cache-pending") {
                guard let persistence = local.persistence else { throw RuntimeError("Missing cache persistence") }
                try require(persistence.status == .pending && localText.contains(AppText.cachePersistence(persistence)),
                            "GUI lost the pending cache warning")
                try require(localText.contains(persistence.error ?? "missing cache error"), "GUI lost the cache write error")
                try require(local.totalTokens == 1000 && local.todayCost?.estimatedCostUSD == 0.004,
                            "Cache failure invalidated verified amounts")
                let textWidth = (AppText.localScanStatus(local) as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 10.5, weight: .medium)]).width
                try require(textWidth <= 416, "Cache warning is clipped in the local status row")
            }
            try require(tooltips(rate).contains(AppText.officialCreditsBalance(payload.selectedRateLimit?.credits)), "GUI balance differs from payload")
            try require(tooltips(rate).contains(AppText.freshnessDetails(freshness.quota, source: .quota)), "GUI lost quota freshness")
            try require(tooltips(rate).contains(AppText.freshnessDetails(freshness.resetCredits, source: .resetCredits)), "GUI lost reset freshness")
            let root = NSView(frame: .zero)
            let layoutStack = {
                root.setFrameSize(NSSize(width: 440, height: rate.frame.height + usage.frame.height))
                usage.frame.origin = .zero
                rate.frame.origin = NSPoint(x: 0, y: usage.frame.height)
            }
            layoutStack()
            for view in [rate, usage] { root.addSubview(view) }
            try render(root, name: name, output: output)
            scenarios += 1
            if name == "complete" {
                // Multi-account stack render: grouped same-email (Pro + Team) + separate email + failed secondary.
                func decodeJSON<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
                    try JSONDecoder().decode(type, from: Data(json.utf8))
                }
                let multiPrimary = RateLimitsMenuView(frame: NSRect(x: 0, y: 0, width: 440, height: 220))
                let multiSecond = RateLimitsMenuView(frame: NSRect(x: 0, y: 0, width: 440, height: 120))
                let multiThird = RateLimitsMenuView(frame: NSRect(x: 0, y: 0, width: 440, height: 120))
                let primaryCtx = try decodeJSON(CodexAccountContext.self, #"{"codexHome":"/Users/fixture/.codex","authenticationSource":"/Users/fixture/.codex/auth.json","accountKey":"key-a","accountLabel":"alice@work.com","limitID":"codex"}"#)
                let teamCtx = try decodeJSON(CodexAccountContext.self, #"{"codexHome":"/Users/fixture/.codex-team","authenticationSource":"/Users/fixture/.codex-team/auth.json","accountKey":"key-a-team","accountLabel":"alice@work.com","limitID":"codex"}"#)
                let secondCtx = try decodeJSON(CodexAccountContext.self, #"{"codexHome":"/Users/fixture/.codex-2","authenticationSource":"/Users/fixture/.codex-2/auth.json","accountKey":"key-b","accountLabel":"bob@personal.com","limitID":"codex"}"#)
                let secondResetsAt = Int(Date().addingTimeInterval(2 * 86_400).timeIntervalSince1970)
                let teamWindow = try decodeJSON(RateLimitWindow.self, #"{"usedPercent":12,"remainingPercent":88,"windowDurationMins":10080,"resetsAt":\#(secondResetsAt)}"#)
                let secondWindow = try decodeJSON(RateLimitWindow.self, #"{"usedPercent":22,"remainingPercent":78,"windowDurationMins":10080,"resetsAt":\#(secondResetsAt)}"#)
                let primaryCredits = try decodeJSON(CreditsSnapshot.self, #"{"hasCredits":true,"unlimited":false,"balance":"13981.53"}"#)
                let secondCredits = try decodeJSON(CreditsSnapshot.self, #"{"hasCredits":true,"unlimited":false,"balance":"12.5"}"#)
                let secondReset = try decodeJSON(ResetCreditsSnapshot.self, #"{"fetchedAtIso":"\#(payload.fetchedAtIso)","availableCount":1,"credits":[],"detailsAvailable":false}"#)
                let failedFresh = RefreshCoordinator.oneShot([.quota: RefreshOutcome(.failed, error: "Token expired"), .credits: RefreshOutcome(.failed, error: "Token expired"), .resetCredits: RefreshOutcome(.failed, error: "Token expired")], attemptedAt: Date(), now: Date())
                let aliceCost = try decodeJSON(WeeklyQuotaCostEstimate.self, #"{"windowStartIso":"2026-11-20T00:00:00Z","windowEndIso":"2026-11-27T00:00:00Z","observationStartIso":"2026-11-21T00:00:00Z","baselineUsedPercent":5,"usedPercent":30,"usedDeltaPercent":25,"observedCostUSD":150,"estimatedQuotaUSD":603,"coveragePercent":100,"pricedTokens":1000,"unpricedTokens":0,"valuation":{"status":"ready","confidence":"medium","reason":null,"estimatedUSD":603,"lowerUSD":540,"upperUSD":680,"sampleCount":12,"effectiveIntervalCount":4,"rejectedIntervalCount":0,"observationSpanSeconds":14400,"effectiveUsedPercent":25,"sampleStartIso":"2026-11-21T00:00:00Z","sampleEndIso":"2026-11-21T04:00:00Z","lastQuotaSampleAtIso":"2026-11-21T04:00:00Z","creditAssumptionsPresent":false,"method":"local-api-intervals-v1"}}"#)
                let bobCost = try decodeJSON(WeeklyQuotaCostEstimate.self, #"{"windowStartIso":"2026-11-20T00:00:00Z","windowEndIso":"2026-11-27T00:00:00Z","observationStartIso":"2026-11-21T00:00:00Z","baselineUsedPercent":2,"usedPercent":22,"usedDeltaPercent":20,"observedCostUSD":18,"estimatedQuotaUSD":92,"coveragePercent":96,"pricedTokens":500,"unpricedTokens":20,"valuation":{"status":"ready","confidence":"medium","reason":null,"estimatedUSD":92,"lowerUSD":80,"upperUSD":105,"sampleCount":6,"effectiveIntervalCount":2,"rejectedIntervalCount":0,"observationSpanSeconds":7200,"effectiveUsedPercent":20,"sampleStartIso":"2026-11-21T00:00:00Z","sampleEndIso":"2026-11-21T02:00:00Z","lastQuotaSampleAtIso":"2026-11-21T02:00:00Z","creditAssumptionsPresent":false,"method":"local-api-intervals-v1"}}"#)
                let alicePro = AccountQuotaSnapshot(codexHome: primaryCtx.codexHome, sourceHomes: [primaryCtx.codexHome, "/Users/fixture/.codex-cli"], isPrimary: true, accountContext: primaryCtx, planType: "pro", weeklyWindow: payload.selectedRateLimit?.weeklyWindow, credits: primaryCredits, resetCredits: payload.resetCredits, quotaFreshness: freshness.quota, creditsFreshness: freshness.credits, resetCreditsFreshness: freshness.resetCredits, error: nil, forecast: payload.selectedRateLimit?.weeklyWindow.flatMap { QuotaForecastEngine.forecast(window: $0, samples: []) }, weeklyQuotaCost: aliceCost)
                let aliceTeam = AccountQuotaSnapshot(codexHome: teamCtx.codexHome, sourceHomes: [teamCtx.codexHome], isPrimary: false, accountContext: teamCtx, planType: "team", weeklyWindow: teamWindow, credits: secondCredits, resetCredits: secondReset, quotaFreshness: freshness.quota, creditsFreshness: freshness.credits, resetCreditsFreshness: freshness.resetCredits, error: nil, forecast: QuotaForecastEngine.forecast(window: teamWindow, samples: []), weeklyQuotaCost: local.weeklyQuotaCost)
                let bobPersonal = AccountQuotaSnapshot(codexHome: secondCtx.codexHome, sourceHomes: [secondCtx.codexHome], isPrimary: false, accountContext: secondCtx, planType: "plus", weeklyWindow: secondWindow, credits: secondCredits, resetCredits: secondReset, quotaFreshness: freshness.quota, creditsFreshness: freshness.credits, resetCreditsFreshness: freshness.resetCredits, error: nil, forecast: QuotaForecastEngine.forecast(window: secondWindow, samples: []), weeklyQuotaCost: bobCost)
                let brokenAccount = AccountQuotaSnapshot(codexHome: "/Users/fixture/.codex-3", sourceHomes: ["/Users/fixture/.codex-3"], isPrimary: false, accountContext: nil, planType: nil, weeklyWindow: nil, credits: nil, resetCredits: nil, quotaFreshness: failedFresh.quota, creditsFreshness: failedFresh.credits, resetCreditsFreshness: failedFresh.resetCredits, error: "Token expired")
                let grouped = AccountQuotaDeduplicator.groupByEmail([alicePro, aliceTeam, bobPersonal, brokenAccount])
                try require(grouped.count == 3 && grouped[0].accounts.count == 2, "Same-email workspaces did not group into one card")
                multiPrimary.update(AccountCardConfiguration(
                    group: grouped[0], showPrimaryBadge: true, forecast: alicePro.forecast, weeklyQuotaCost: aliceCost, localUsageStale: false, fullRefreshSnapshot: freshness
                ))
                multiSecond.update(AccountCardConfiguration(
                    group: grouped[1], showPrimaryBadge: true, forecast: nil, weeklyQuotaCost: nil, localUsageStale: false, fullRefreshSnapshot: nil
                ))
                multiThird.update(AccountCardConfiguration(
                    group: grouped[2], showPrimaryBadge: true, forecast: nil, weeklyQuotaCost: nil, localUsageStale: false, fullRefreshSnapshot: nil
                ))
                let multiRoot = NSView(frame: NSRect(x: 0, y: 0, width: 440, height: multiPrimary.frame.height + multiSecond.frame.height + multiThird.frame.height))
                multiThird.frame.origin = .zero
                multiSecond.frame.origin = NSPoint(x: 0, y: multiThird.frame.height)
                multiPrimary.frame.origin = NSPoint(x: 0, y: multiThird.frame.height + multiSecond.frame.height)
                for view in [multiPrimary, multiSecond, multiThird] { multiRoot.addSubview(view) }
                try render(multiRoot, name: "multi-account", output: output)

                // Replay the GUI's retained-data state after a failed refresh.
                let at = Date()
                var coordinator = RefreshCoordinator(accountIdentity: "fixture")
                for lane in RefreshLane.allCases {
                    let ticket = coordinator.request(lane, reason: .manual, now: at)!
                    coordinator.complete(ticket, outcomes: Dictionary(uniqueKeysWithValues: lane.sources.map { ($0, RefreshOutcome(.success, at: at)) }), now: at)
                    let failed = coordinator.request(lane, reason: .manual, now: at)!
                    coordinator.complete(failed, outcomes: Dictionary(uniqueKeysWithValues: lane.sources.map { ($0, RefreshOutcome(.failed, error: "Fixture offline")) }), now: at)
                }
                let stale = coordinator.snapshot(now: at.addingTimeInterval(601))
                rate.update(AccountCardConfiguration(
                    account: AccountQuotaSnapshot(
                        codexHome: payload.accountContext?.codexHome ?? "",
                        sourceHomes: payload.accountContext.map { [$0.codexHome] } ?? [],
                        isPrimary: true,
                        accountContext: payload.accountContext,
                        weeklyWindow: payload.selectedRateLimit?.weeklyWindow,
                        credits: payload.selectedRateLimit?.credits,
                        resetCredits: payload.resetCredits,
                        quotaFreshness: stale.quota,
                        creditsFreshness: stale.credits,
                        resetCreditsFreshness: stale.resetCredits,
                        error: stale.quota.error
                    ),
                    showPrimaryBadge: false,
                    forecast: nil,
                    weeklyQuotaCost: nil,
                    localUsageStale: stale.localUsage.isStale,
                    fullRefreshSnapshot: stale
                ))
                usage.update(local, freshness: stale.localUsage)
                layoutStack()
                try require(tooltips(rate).contains("Fixture offline") && tooltips(usage).contains("Fixture offline"), "Retained-data failure disappeared")
                try render(root, name: "stale", output: output)
                // Account clearing must accept nil data in every view.
                let idle = RefreshCoordinator(accountIdentity: "new-account").snapshot(now: at)
                rate.update(AccountCardConfiguration(
                    account: AccountQuotaSnapshot(
                        codexHome: "",
                        sourceHomes: [],
                        isPrimary: true,
                        accountContext: nil,
                        weeklyWindow: nil,
                        credits: nil,
                        resetCredits: nil,
                        quotaFreshness: idle.quota,
                        creditsFreshness: idle.credits,
                        resetCreditsFreshness: idle.resetCredits,
                        error: nil
                    ),
                    showPrimaryBadge: false,
                    forecast: nil,
                    weeklyQuotaCost: nil,
                    localUsageStale: idle.localUsage.isStale,
                    fullRefreshSnapshot: idle
                ))
                usage.update(nil, freshness: idle.localUsage)
                layoutStack()
                try require(!tooltips(usage).contains(local.display?.estimatedCreditsLabel ?? "nonexistent"), "Old account amount survived clearing")
                try require(!tooltips(rate).contains("12.5"), "Old account balance survived clearing")
                try render(root, name: "cleared", output: output)
                scenarios += 3
            }
        }
        try verifyCodexHomes(output: output)
        try verifyUsageBreakdown(output: output)
        scenarios += 4
        print("AppKit verification passed: \(scenarios) shared-data/state scenarios, light and dark renders in \(output.path)")
    }

    @MainActor private static func verifyUsageBreakdown(output: URL) throws {
        func decodeJSON<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
            try JSONDecoder().decode(type, from: Data(json.utf8))
        }
        let home = URL(fileURLWithPath: "/Users/fixture")
        let aliceCtx = try decodeJSON(CodexAccountContext.self, #"{"codexHome":"/Users/fixture/.codex","authenticationSource":"/Users/fixture/.codex/auth.json","accountKey":"k-a","accountLabel":"alice@work.com","limitID":"codex"}"#)
        let bobCtx = try decodeJSON(CodexAccountContext.self, #"{"codexHome":"/Users/fixture/.codex-2","authenticationSource":"/Users/fixture/.codex-2/auth.json","accountKey":"k-b","accountLabel":"bob@personal.com","limitID":"codex"}"#)

        let accounts = [
            AccountQuotaSnapshot(codexHome: aliceCtx.codexHome, sourceHomes: [aliceCtx.codexHome, "/Users/fixture/.codex-cli"], isPrimary: true, accountContext: aliceCtx, planType: "pro", weeklyWindow: nil, credits: nil, resetCredits: nil, quotaFreshness: nil, creditsFreshness: nil, resetCreditsFreshness: nil, error: nil),
            AccountQuotaSnapshot(codexHome: bobCtx.codexHome, sourceHomes: [bobCtx.codexHome], isPrimary: false, accountContext: bobCtx, planType: "plus", weeklyWindow: nil, credits: nil, resetCredits: nil, quotaFreshness: nil, creditsFreshness: nil, resetCreditsFreshness: nil, error: nil),
        ]

        let astra = UsageModelBreakdown(model: "gpt-6.2-astra", canonicalModel: "gpt-6.2-astra", inputTokens: 820_000, cachedInputTokens: 640_000, cacheWriteInputTokens: 0, outputTokens: 120_000, totalTokens: 940_000, estimatedCostUSD: 1.84, apiPricedTokens: 940_000, apiUnpricedTokens: 0, apiNotApplicableTokens: 0, estimatedCredits: 46.0, creditPricedTokens: 940_000, creditUnpricedTokens: 0, creditExemptTokens: 0)
        let sol = UsageModelBreakdown(model: "gpt-6.2-sol", canonicalModel: "gpt-6.2-sol", inputTokens: 250_000, cachedInputTokens: 180_000, cacheWriteInputTokens: 0, outputTokens: 45_000, totalTokens: 295_000, estimatedCostUSD: 0.42, apiPricedTokens: 295_000, apiUnpricedTokens: 0, apiNotApplicableTokens: 0, estimatedCredits: 10.5, creditPricedTokens: 295_000, creditUnpricedTokens: 0, creditExemptTokens: 0)
        let safety = UsageModelBreakdown(model: "codex-auto-review", canonicalModel: nil, inputTokens: 18_000, cachedInputTokens: 0, cacheWriteInputTokens: 0, outputTokens: 2_000, totalTokens: 20_000, estimatedCostUSD: nil, apiPricedTokens: 0, apiUnpricedTokens: 0, apiNotApplicableTokens: 20_000, estimatedCredits: 0, creditPricedTokens: 20_000, creditUnpricedTokens: 0, creditExemptTokens: 20_000)
        let bobSol = UsageModelBreakdown(model: "gpt-6.1-sol", canonicalModel: "gpt-6.1-sol", inputTokens: 160_000, cachedInputTokens: 90_000, cacheWriteInputTokens: 0, outputTokens: 25_000, totalTokens: 185_000, estimatedCostUSD: 0.28, apiPricedTokens: 185_000, apiUnpricedTokens: 0, apiNotApplicableTokens: 0, estimatedCredits: 7.0, creditPricedTokens: 185_000, creditUnpricedTokens: 0, creditExemptTokens: 0)

        let homeBreakdowns = [
            HomeUsageBreakdown(codexHome: aliceCtx.codexHome, totalTokens: 1_255_000, inputTokens: 1_088_000, cachedInputTokens: 820_000, cacheWriteInputTokens: 0, outputTokens: 167_000, eventCount: 24, hasIncompleteBreakdown: false, estimatedCostUSD: 2.26, apiCoveragePercent: 100, apiPricedTokens: 1_235_000, apiUnpricedTokens: 0, apiNotApplicableTokens: 20_000, estimatedCredits: 56.5, creditCoveragePercent: 100, creditPricedTokens: 1_255_000, creditUnpricedTokens: 0, creditExemptTokens: 20_000, models: [astra, sol, safety]),
            HomeUsageBreakdown(codexHome: bobCtx.codexHome, totalTokens: 185_000, inputTokens: 160_000, cachedInputTokens: 90_000, cacheWriteInputTokens: 0, outputTokens: 25_000, eventCount: 6, hasIncompleteBreakdown: false, estimatedCostUSD: 0.28, apiCoveragePercent: 100, apiPricedTokens: 185_000, apiUnpricedTokens: 0, apiNotApplicableTokens: 0, estimatedCredits: 7.0, creditCoveragePercent: 100, creditPricedTokens: 185_000, creditUnpricedTokens: 0, creditExemptTokens: 0, models: [bobSol]),
        ]

        let built = AccountUsageBreakdownBuilder.build(accounts: accounts, homeBreakdowns: homeBreakdowns, localUsage: nil, home: home)
        let report = AccountUsageBreakdownReport(localDate: "2026-11-25", pricingMetadata: nil, all: built.all, accounts: built.accounts)
        let view = UsageBreakdownView(report: report)
        view.layoutSubtreeIfNeeded()
        try require(view.selectedAccountID == "all" && view.displayedAccountCount == 3 && view.displayedModelCount == 4,
                    "All-accounts breakdown view lost account or model rows")
        try render(view, name: "usage-breakdown-all", output: output)

        view.selectAccount(id: report.accounts[0].id)
        view.layoutSubtreeIfNeeded()
        try require(view.selectedAccountID == report.accounts[0].id && view.displayedAccountCount == 3 && view.displayedModelCount == 3,
                    "Single-account breakdown view did not keep master-detail accounts or filter models cleanly")
        try render(view, name: "usage-breakdown-account", output: output)

        view.sortModels(by: "api", ascending: true)
        let sortedNames = view.displayedModels.map(\.model)
        try require(sortedNames == ["gpt-6.2-sol", "gpt-6.2-astra", "codex-auto-review"],
                    "Model column sorting did not order priced rows ascending with N/A last: \(sortedNames)")
    }

    @MainActor private static func verifyCodexHomes(output: URL) throws {
        let manager = FileManager.default
        let home = manager.temporaryDirectory.appendingPathComponent("codex-homes-ui-\(UUID())")
        let suite = "codex-homes-ui-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { try? manager.removeItem(at: home); defaults.removePersistentDomain(forName: suite) }
        for name in [".codex", ".codex-cli", ".codex-3"] {
            let directory = home.appendingPathComponent(name)
            try manager.createDirectory(at: directory.appendingPathComponent("sessions"), withIntermediateDirectories: true)
            try Data("fixture".utf8).write(to: directory.appendingPathComponent("config.toml"))
            try Data("credentials are not inspected".utf8).write(to: directory.appendingPathComponent("auth.json"))
        }
        let initial = CodexHomePreferences.load(defaults: defaults, home: home)
        try require(URL(fileURLWithPath: initial.activeHome).lastPathComponent == ".codex", "Desktop inherited the CLI profile")
        let view = CodexHomesView(selection: initial, home: home)
        view.layoutSubtreeIfNeeded()
        try require(view.candidateCount == 3 && view.checkedPaths.count == 3, "Discovered profiles missing from settings")
        try render(view, name: "codex-folders", output: output)
        let cliIndex = view.accountPopup.itemArray.firstIndex { $0.title == "~/.codex-cli" }!
        view.accountPopup.selectItem(at: cliIndex)
        try require(NSApp.sendAction(view.accountPopup.action!, to: view.accountPopup.target, from: view.accountPopup), "Account selection action failed")
        try require(URL(fileURLWithPath: view.selection.activeHome).lastPathComponent == ".codex-cli", "Account folder did not switch")
        func checkbox(_ name: String, in root: NSView) -> NSButton? {
            if let button = root as? NSButton, !(button is NSPopUpButton), button.title == name { return button }
            for child in root.subviews { if let found = checkbox(name, in: child) { return found } }
            return nil
        }
        guard let active = checkbox("~/.codex-cli", in: view), let extra = checkbox("~/.codex-3", in: view) else {
            throw RuntimeError("Missing local folder checkboxes")
        }
        try require(!active.isEnabled && active.state == .on, "Active account could be excluded from local stats")
        extra.performClick(nil)
        try require(view.checkedPaths.count == 2, "Excluding a daily folder failed")
        var applied: CodexHomeSelection?
        view.onApply = { selection in try CodexHomePreferences.save(selection, defaults: defaults); applied = selection }
        view.applySelection()
        try require(applied == view.selection && CodexHomePreferences.load(defaults: defaults, home: home) == view.selection,
                    "Folder choices were not persisted for restart")
        let saved = view.selection
        let newFolder = home.appendingPathComponent(".codex-new/sessions")
        try manager.createDirectory(at: newFolder, withIntermediateDirectories: true)
        view.reloadCandidates()
        try require(view.candidateCount == 4 && view.selection == saved, "Rescan changed the saved daily scope")
        view.onApply = { _ in throw RuntimeError("fixture preference failure") }
        view.applySelection()
        try require(view.subviews.compactMap { $0 as? NSTextField }.contains { $0.stringValue == AppText.folderApplyError },
                    "Folder save error was hidden")
        defaults.set(Data(#"{"activeHome":"relative","localHomes":[]}"#.utf8), forKey: CodexHomePreferences.key)
        try require(CodexHomePreferences.load(defaults: defaults, home: home) == .initial(home: home), "Invalid folder preference did not recover")
        let removed = home.appendingPathComponent("removed-profile")
        let missing = CodexHomesView(selection: CodexHomeSelection(activeHome: removed, localHomes: [removed]), home: home)
        var acceptedMissing = false
        missing.onApply = { _ in acceptedMissing = true }
        missing.applySelection()
        try require(!acceptedMissing, "An unavailable account was applied")
        missing.layoutSubtreeIfNeeded()
        try render(missing, name: "codex-folders-missing", output: output)
        let firstRow = checkbox("~/.codex", in: missing)!
        try require(firstRow.superview!.visibleRect.contains(firstRow.frame), "Folder list initially clipped its first row")
        missing.accountPopup.selectItem(at: missing.accountPopup.itemArray.firstIndex { $0.title == "~/.codex" }!)
        _ = NSApp.sendAction(missing.accountPopup.action!, to: missing.accountPopup.target, from: missing.accountPopup)
        checkbox("~/removed-profile", in: missing)?.performClick(nil)
        missing.applySelection()
        try require(acceptedMissing && missing.selection.localHomes.count == 1, "Missing selected folder could not be replaced and excluded")
        let cancelView = CodexHomesView(selection: initial, home: home)
        var cancelled = false
        cancelView.onCancel = { cancelled = true }
        checkbox(AppText.cancelFolderSelection, in: cancelView)?.performClick(nil)
        try require(cancelled, "Cancelling folder selection failed")

        // Verify removing a non-active folder persists exclusion and can be restored.
        let removeView = CodexHomesView(selection: initial, home: home)
        let thirdPath = CodexHomeDiscovery.candidate(home.appendingPathComponent(".codex-3")).path
        removeView.removeCandidate(path: thirdPath)
        try require(removeView.candidateCount == 3 && removeView.removedPaths.contains(thirdPath), "Removing a folder did not hide it")
        removeView.reloadCandidates()
        try require(removeView.candidateCount == 3, "Rescan resurrected a removed folder")
        var savedWithExclusion: CodexHomeSelection?
        removeView.onApply = { selection in try CodexHomePreferences.save(selection, defaults: defaults); savedWithExclusion = selection }
        removeView.applySelection()
        try require(savedWithExclusion?.excludedHomes.contains(thirdPath) == true
                    && CodexHomePreferences.load(defaults: defaults, home: home).excludedHomes.contains(thirdPath),
                    "Excluded folder was not persisted")
        removeView.restoreRemovedFolders()
        try require(removeView.candidateCount == 4 && removeView.removedPaths.isEmpty, "Restoring removed folders failed")
    }

    @MainActor private static func tooltips(_ view: NSView) -> String {
        ([view.toolTip].compactMap { $0 } + view.subviews.map(tooltips)).joined(separator: "\n")
    }
    private static func withoutDisplayText(_ value: Any) -> Any {
        if let object = value as? [String: Any] {
            return object.filter { $0.key != "display" }.mapValues(withoutDisplayText)
        }
        if let array = value as? [Any] { return array.map(withoutDisplayText) }
        return value
    }
    private static func require(_ condition: Bool, _ message: String) throws {
        if !condition { throw RuntimeError(message) }
    }
    @MainActor private static func render(_ root: NSView, name: String, output: URL) throws {
        let window = NSWindow(contentRect: root.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = root
        root.wantsLayer = true
        for (mode, appearanceName) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let appearance = NSAppearance(named: appearanceName)!
            window.appearance = appearance
            var rendered: Data?
            appearance.performAsCurrentDrawingAppearance {
                root.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
                root.layoutSubtreeIfNeeded()
                root.displayIfNeeded()
                if let bitmap = root.bitmapImageRepForCachingDisplay(in: root.bounds) {
                    root.cacheDisplay(in: root.bounds, to: bitmap)
                    rendered = bitmap.representation(using: .png, properties: [:])
                }
            }
            guard let rendered, rendered.count > 1000 else { throw RuntimeError("AppKit rendering failed: \(name)/\(mode)") }
            try rendered.write(to: output.appendingPathComponent("\(name)-\(mode).png"))
        }
        window.contentView = nil
    }
}
