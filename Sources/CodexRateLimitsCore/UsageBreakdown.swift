import Foundation

/// Per-model token, purchased-credit equivalent, and Standard API equivalent breakdown for a single day.
public struct UsageModelBreakdown: Equatable, Sendable {
    public let model: String
    public let canonicalModel: String?
    public let inputTokens: Int64
    public let cachedInputTokens: Int64
    public let cacheWriteInputTokens: Int64
    public let outputTokens: Int64
    public let totalTokens: Int64
    public let estimatedCostUSD: Double?
    public let apiPricedTokens: Int64
    public let apiUnpricedTokens: Int64
    public let apiNotApplicableTokens: Int64
    public let estimatedCredits: Double?
    public let creditPricedTokens: Int64
    public let creditUnpricedTokens: Int64
    public let creditExemptTokens: Int64

    public init(
        model: String,
        canonicalModel: String?,
        inputTokens: Int64,
        cachedInputTokens: Int64,
        cacheWriteInputTokens: Int64,
        outputTokens: Int64,
        totalTokens: Int64,
        estimatedCostUSD: Double?,
        apiPricedTokens: Int64,
        apiUnpricedTokens: Int64,
        apiNotApplicableTokens: Int64,
        estimatedCredits: Double?,
        creditPricedTokens: Int64,
        creditUnpricedTokens: Int64,
        creditExemptTokens: Int64
    ) {
        self.model = model
        self.canonicalModel = canonicalModel
        self.inputTokens = inputTokens
        self.cachedInputTokens = cachedInputTokens
        self.cacheWriteInputTokens = cacheWriteInputTokens
        self.outputTokens = outputTokens
        self.totalTokens = totalTokens
        self.estimatedCostUSD = estimatedCostUSD
        self.apiPricedTokens = apiPricedTokens
        self.apiUnpricedTokens = apiUnpricedTokens
        self.apiNotApplicableTokens = apiNotApplicableTokens
        self.estimatedCredits = estimatedCredits
        self.creditPricedTokens = creditPricedTokens
        self.creditUnpricedTokens = creditUnpricedTokens
        self.creditExemptTokens = creditExemptTokens
    }

    public var newInputTokens: Int64 {
        max(0, max(0, inputTokens - cachedInputTokens) - cacheWriteInputTokens)
    }

    public var isFreeSafetyCheck: Bool {
        totalTokens > 0 && creditExemptTokens == totalTokens && apiNotApplicableTokens == totalTokens
    }

    public var isAPINotApplicable: Bool {
        apiNotApplicableTokens > 0 && apiPricedTokens == 0 && apiUnpricedTokens == 0
    }

    public var isAPIPartial: Bool {
        apiUnpricedTokens > 0 && estimatedCostUSD != nil
    }

    public var isCreditsPartial: Bool {
        creditUnpricedTokens > 0 && estimatedCredits != nil
    }
}

/// Daily local usage breakdown attributed to one canonical Codex home directory.
public struct HomeUsageBreakdown: Equatable, Sendable {
    public let codexHome: String
    public let totalTokens: Int64
    public let inputTokens: Int64
    public let cachedInputTokens: Int64
    public let cacheWriteInputTokens: Int64
    public let outputTokens: Int64
    public let eventCount: Int
    public let hasIncompleteBreakdown: Bool
    public let estimatedCostUSD: Double?
    public let apiCoveragePercent: Double
    public let apiPricedTokens: Int64
    public let apiUnpricedTokens: Int64
    public let apiNotApplicableTokens: Int64
    public let estimatedCredits: Double?
    public let creditCoveragePercent: Double
    public let creditPricedTokens: Int64
    public let creditUnpricedTokens: Int64
    public let creditExemptTokens: Int64
    public let models: [UsageModelBreakdown]

    public init(
        codexHome: String,
        totalTokens: Int64,
        inputTokens: Int64,
        cachedInputTokens: Int64,
        cacheWriteInputTokens: Int64,
        outputTokens: Int64,
        eventCount: Int,
        hasIncompleteBreakdown: Bool,
        estimatedCostUSD: Double?,
        apiCoveragePercent: Double,
        apiPricedTokens: Int64,
        apiUnpricedTokens: Int64,
        apiNotApplicableTokens: Int64,
        estimatedCredits: Double?,
        creditCoveragePercent: Double,
        creditPricedTokens: Int64,
        creditUnpricedTokens: Int64,
        creditExemptTokens: Int64,
        models: [UsageModelBreakdown]
    ) {
        self.codexHome = codexHome
        self.totalTokens = totalTokens
        self.inputTokens = inputTokens
        self.cachedInputTokens = cachedInputTokens
        self.cacheWriteInputTokens = cacheWriteInputTokens
        self.outputTokens = outputTokens
        self.eventCount = eventCount
        self.hasIncompleteBreakdown = hasIncompleteBreakdown
        self.estimatedCostUSD = estimatedCostUSD
        self.apiCoveragePercent = apiCoveragePercent
        self.apiPricedTokens = apiPricedTokens
        self.apiUnpricedTokens = apiUnpricedTokens
        self.apiNotApplicableTokens = apiNotApplicableTokens
        self.estimatedCredits = estimatedCredits
        self.creditCoveragePercent = creditCoveragePercent
        self.creditPricedTokens = creditPricedTokens
        self.creditUnpricedTokens = creditUnpricedTokens
        self.creditExemptTokens = creditExemptTokens
        self.models = models
    }
}

/// Account-scoped (or all-accounts) aggregated usage breakdown ready for UI display.
public struct AccountUsageBreakdown: Equatable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let isAllAccounts: Bool
    public let isPrimary: Bool
    public let totalTokens: Int64
    public let inputTokens: Int64
    public let cachedInputTokens: Int64
    public let cacheWriteInputTokens: Int64
    public let outputTokens: Int64
    public let eventCount: Int
    public let hasIncompleteBreakdown: Bool
    public let estimatedCostUSD: Double?
    public let apiCoveragePercent: Double
    public let apiPricedTokens: Int64
    public let apiUnpricedTokens: Int64
    public let apiNotApplicableTokens: Int64
    public let estimatedCredits: Double?
    public let creditCoveragePercent: Double
    public let creditPricedTokens: Int64
    public let creditUnpricedTokens: Int64
    public let creditExemptTokens: Int64
    public let models: [UsageModelBreakdown]

    public var newInputTokens: Int64 {
        max(0, max(0, inputTokens - cachedInputTokens) - cacheWriteInputTokens)
    }

    public var cacheHitPercent: Double? {
        guard !hasIncompleteBreakdown, inputTokens > 0 else { return nil }
        return max(0, min(100, Double(cachedInputTokens) / Double(inputTokens) * 100))
    }

    public var isAPINotApplicable: Bool {
        apiNotApplicableTokens > 0 && apiPricedTokens == 0 && apiUnpricedTokens == 0
    }

    public var isAPIPartial: Bool {
        apiUnpricedTokens > 0 && estimatedCostUSD != nil
    }

    public var isCreditsPartial: Bool {
        creditUnpricedTokens > 0 && estimatedCredits != nil
    }
}

public struct AccountUsageBreakdownReport: Equatable, Sendable {
    public let localDate: String?
    public let pricingMetadata: UsagePricingMetadata?
    public let all: AccountUsageBreakdown
    public let accounts: [AccountUsageBreakdown]

    public init(
        localDate: String?,
        pricingMetadata: UsagePricingMetadata?,
        all: AccountUsageBreakdown,
        accounts: [AccountUsageBreakdown]
    ) {
        self.localDate = localDate
        self.pricingMetadata = pricingMetadata
        self.all = all
        self.accounts = accounts
    }
}

public enum AccountUsageBreakdownBuilder {
    static func modelBreakdowns(cost: UsageCostEstimate, credits: UsageCreditEstimate) -> [UsageModelBreakdown] {
        let creditByModel = Dictionary(uniqueKeysWithValues: credits.models.map { ($0.model, $0) })
        let costByModel = Dictionary(uniqueKeysWithValues: cost.models.map { ($0.model, $0) })
        let allModels = Set(cost.models.map(\.model)).union(credits.models.map(\.model))

        var rows: [UsageModelBreakdown] = []
        rows.reserveCapacity(allModels.count)
        for model in allModels {
            let api = costByModel[model]
            let credit = creditByModel[model]
            let total = api?.totalTokens ?? credit?.totalTokens ?? 0
            let apiNotApplicable = api?.notApplicableTokens ?? 0
            let apiUnpriced = api?.unpricedTokens ?? (api?.estimatedCostUSD == nil ? max(0, total - apiNotApplicable) : 0)
            let apiPriced = max(0, total - apiUnpriced - apiNotApplicable)
            let creditUnpriced = credit?.unpricedTokens ?? (credit?.estimatedCredits == nil ? total : 0)
            let creditExempt = credit?.exemptTokens ?? 0
            let creditPriced = max(0, total - creditUnpriced)
            rows.append(UsageModelBreakdown(
                model: model,
                canonicalModel: api?.canonicalModel ?? credit?.canonicalModel,
                inputTokens: api?.inputTokens ?? 0,
                cachedInputTokens: api?.cachedInputTokens ?? 0,
                cacheWriteInputTokens: api?.cacheWriteInputTokens ?? 0,
                outputTokens: api?.outputTokens ?? 0,
                totalTokens: total,
                estimatedCostUSD: api?.estimatedCostUSD,
                apiPricedTokens: apiPriced,
                apiUnpricedTokens: apiUnpriced,
                apiNotApplicableTokens: apiNotApplicable,
                estimatedCredits: credit?.estimatedCredits,
                creditPricedTokens: creditPriced,
                creditUnpricedTokens: creditUnpriced,
                creditExemptTokens: creditExempt
            ))
        }
        rows.sort { $0.totalTokens == $1.totalTokens ? $0.model < $1.model : $0.totalTokens > $1.totalTokens }
        return rows
    }

    static func homeBreakdown(
        codexHome: String,
        totals: TokenUsage,
        eventCount: Int,
        cost: UsageCostEstimate,
        credits: UsageCreditEstimate
    ) -> HomeUsageBreakdown {
        HomeUsageBreakdown(
            codexHome: codexHome,
            totalTokens: totals.totalTokens,
            inputTokens: totals.inputTokens,
            cachedInputTokens: totals.cachedInputTokens,
            cacheWriteInputTokens: totals.cacheWriteInputTokens,
            outputTokens: totals.outputTokens,
            eventCount: eventCount,
            hasIncompleteBreakdown: !totals.hasCompleteBreakdown,
            estimatedCostUSD: cost.estimatedCostUSD,
            apiCoveragePercent: cost.coveragePercent,
            apiPricedTokens: cost.pricedTokens,
            apiUnpricedTokens: cost.unpricedTokens,
            apiNotApplicableTokens: cost.notApplicableTokens ?? 0,
            estimatedCredits: credits.estimatedCredits,
            creditCoveragePercent: credits.coveragePercent,
            creditPricedTokens: credits.pricedTokens,
            creditUnpricedTokens: credits.unpricedTokens,
            creditExemptTokens: credits.exemptTokens ?? 0,
            models: modelBreakdowns(cost: cost, credits: credits)
        )
    }

    /// Synthesizes a single combined home breakdown from a `LocalUsageSnapshot` when per-home breakdowns
    /// are unavailable (for example, decoded fixture snapshots).
    public static func fallbackHomeBreakdown(from snapshot: LocalUsageSnapshot, codexHome: String) -> HomeUsageBreakdown {
        let cost = snapshot.todayCost ?? UsageCostEstimate(
            estimatedCostUSD: snapshot.totalTokens == 0 ? 0 : nil,
            coveragePercent: snapshot.totalTokens == 0 ? 100 : 0,
            pricedTokens: 0,
            unpricedTokens: snapshot.totalTokens,
            models: [],
            notApplicableTokens: nil
        )
        let credits = snapshot.todayCredits ?? UsageCreditEstimate(
            estimatedCredits: snapshot.totalTokens == 0 ? 0 : nil,
            coveragePercent: snapshot.totalTokens == 0 ? 100 : 0,
            pricedTokens: 0,
            unpricedTokens: snapshot.totalTokens,
            assumedStandardTokens: 0,
            models: [],
            exemptTokens: nil
        )
        return HomeUsageBreakdown(
            codexHome: codexHome,
            totalTokens: snapshot.totalTokens,
            inputTokens: snapshot.inputTokens,
            cachedInputTokens: snapshot.cachedInputTokens,
            cacheWriteInputTokens: snapshot.cacheWriteInputTokens,
            outputTokens: snapshot.outputTokens,
            eventCount: snapshot.eventCount,
            hasIncompleteBreakdown: snapshot.hasIncompleteTokenBreakdown,
            estimatedCostUSD: cost.estimatedCostUSD,
            apiCoveragePercent: cost.coveragePercent,
            apiPricedTokens: cost.pricedTokens,
            apiUnpricedTokens: cost.unpricedTokens,
            apiNotApplicableTokens: cost.notApplicableTokens ?? 0,
            estimatedCredits: credits.estimatedCredits,
            creditCoveragePercent: credits.coveragePercent,
            creditPricedTokens: credits.pricedTokens,
            creditUnpricedTokens: credits.unpricedTokens,
            creditExemptTokens: credits.exemptTokens ?? 0,
            models: modelBreakdowns(cost: cost, credits: credits)
        )
    }

    public static func build(
        accounts: [AccountQuotaSnapshot],
        homeBreakdowns: [HomeUsageBreakdown],
        localUsage: LocalUsageSnapshot?,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> AccountUsageBreakdownReport {
        let effectiveBreakdowns: [HomeUsageBreakdown]
        if homeBreakdowns.isEmpty, let localUsage, let primaryHome = accounts.first?.codexHome, !primaryHome.isEmpty {
            effectiveBreakdowns = [fallbackHomeBreakdown(from: localUsage, codexHome: primaryHome)]
        } else {
            effectiveBreakdowns = homeBreakdowns
        }

        let byHome = Dictionary(uniqueKeysWithValues: effectiveBreakdowns.map {
            (CodexPaths.canonical(URL(fileURLWithPath: $0.codexHome)).path, $0)
        })
        let emailCounts = Dictionary(grouping: accounts.compactMap {
            $0.accountContext?.accountLabel?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }.filter { !$0.isEmpty }, by: { $0 }).mapValues(\.count)

        var claimedHomes: Set<String> = []
        var accountRows: [AccountUsageBreakdown] = []

        for account in accounts {
            let canonicalHomes = account.sourceHomes
                .filter { !$0.isEmpty }
                .map { CodexPaths.canonical(URL(fileURLWithPath: $0)).path }
            let matched = canonicalHomes.compactMap { path -> HomeUsageBreakdown? in
                claimedHomes.insert(path)
                return byHome[path]
            }
            let baseTitle = AccountTagFormatter.displayTitle(for: account, home: home)
            let email = account.accountContext?.accountLabel?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let title: String
            if let email, (emailCounts[email] ?? 0) > 1 {
                title = "\(baseTitle) (\(AccountTagFormatter.workspaceTitle(for: account, home: home)))"
            } else {
                title = baseTitle
            }
            let subtitle = canonicalHomes.map { AccountTagFormatter.displayPath($0, home: home) }.joined(separator: ", ")
            accountRows.append(mergeHomes(
                matched,
                id: "account:\(account.codexHome)",
                title: title,
                subtitle: subtitle,
                isAllAccounts: false,
                isPrimary: account.isPrimary
            ))
        }

        // Preserve any checked log-only folders that had usage today so totals match 100%.
        let unclaimed = effectiveBreakdowns
            .filter { breakdown in
                let canonical = CodexPaths.canonical(URL(fileURLWithPath: breakdown.codexHome)).path
                return !claimedHomes.contains(canonical) && (breakdown.totalTokens > 0 || breakdown.eventCount > 0)
            }
            .sorted { $0.codexHome < $1.codexHome }

        for extra in unclaimed {
            let display = AccountTagFormatter.displayPath(extra.codexHome, home: home)
            accountRows.append(mergeHomes(
                [extra],
                id: "home:\(extra.codexHome)",
                title: display,
                subtitle: display,
                isAllAccounts: false,
                isPrimary: false
            ))
        }

        let allTitle = AppText.allAccountsOption(count: max(1, accountRows.count))
        let allSubtitle = accountRows.map(\.title).joined(separator: " · ")
        let allBreakdowns: [HomeUsageBreakdown]
        if !effectiveBreakdowns.isEmpty {
            allBreakdowns = effectiveBreakdowns
        } else if let localUsage {
            allBreakdowns = [fallbackHomeBreakdown(from: localUsage, codexHome: "")]
        } else {
            allBreakdowns = []
        }
        let allSummary = mergeHomes(
            allBreakdowns,
            id: "all",
            title: allTitle,
            subtitle: allSubtitle,
            isAllAccounts: true,
            isPrimary: false
        )

        return AccountUsageBreakdownReport(
            localDate: localUsage?.localDate,
            pricingMetadata: localUsage?.pricing,
            all: allSummary,
            accounts: accountRows
        )
    }

    private static func mergeHomes(
        _ homes: [HomeUsageBreakdown],
        id: String,
        title: String,
        subtitle: String,
        isAllAccounts: Bool,
        isPrimary: Bool
    ) -> AccountUsageBreakdown {
        var totalTokens: Int64 = 0
        var inputTokens: Int64 = 0
        var cachedInputTokens: Int64 = 0
        var cacheWriteInputTokens: Int64 = 0
        var outputTokens: Int64 = 0
        var eventCount = 0
        var hasIncompleteBreakdown = false

        var apiUSD = 0.0
        var apiPriced: Int64 = 0
        var apiUnpriced: Int64 = 0
        var apiNotApplicable: Int64 = 0

        var creditsValue = 0.0
        var creditPriced: Int64 = 0
        var creditUnpriced: Int64 = 0
        var creditExempt: Int64 = 0

        struct MutableModel {
            var canonicalModel: String?
            var inputTokens: Int64 = 0
            var cachedInputTokens: Int64 = 0
            var cacheWriteInputTokens: Int64 = 0
            var outputTokens: Int64 = 0
            var totalTokens: Int64 = 0
            var apiUSD = 0.0
            var apiPriced: Int64 = 0
            var apiUnpriced: Int64 = 0
            var apiNotApplicable: Int64 = 0
            var creditsValue = 0.0
            var creditPriced: Int64 = 0
            var creditUnpriced: Int64 = 0
            var creditExempt: Int64 = 0
        }
        var modelsMap: [String: MutableModel] = [:]

        for home in homes {
            totalTokens += home.totalTokens
            inputTokens += home.inputTokens
            cachedInputTokens += home.cachedInputTokens
            cacheWriteInputTokens += home.cacheWriteInputTokens
            outputTokens += home.outputTokens
            eventCount += home.eventCount
            hasIncompleteBreakdown = hasIncompleteBreakdown || home.hasIncompleteBreakdown

            if let cost = home.estimatedCostUSD, home.apiPricedTokens > 0 { apiUSD += cost }
            apiPriced += home.apiPricedTokens
            apiUnpriced += home.apiUnpricedTokens
            apiNotApplicable += home.apiNotApplicableTokens

            if let cr = home.estimatedCredits, home.creditPricedTokens > 0 { creditsValue += cr }
            creditPriced += home.creditPricedTokens
            creditUnpriced += home.creditUnpricedTokens
            creditExempt += home.creditExemptTokens

            for row in home.models {
                var acc = modelsMap[row.model] ?? MutableModel(canonicalModel: row.canonicalModel)
                acc.canonicalModel = acc.canonicalModel ?? row.canonicalModel
                acc.inputTokens += row.inputTokens
                acc.cachedInputTokens += row.cachedInputTokens
                acc.cacheWriteInputTokens += row.cacheWriteInputTokens
                acc.outputTokens += row.outputTokens
                acc.totalTokens += row.totalTokens
                if let cost = row.estimatedCostUSD, row.apiPricedTokens > 0 { acc.apiUSD += cost }
                acc.apiPriced += row.apiPricedTokens
                acc.apiUnpriced += row.apiUnpricedTokens
                acc.apiNotApplicable += row.apiNotApplicableTokens
                if let cr = row.estimatedCredits, row.creditPricedTokens > 0 { acc.creditsValue += cr }
                acc.creditPriced += row.creditPricedTokens
                acc.creditUnpriced += row.creditUnpricedTokens
                acc.creditExempt += row.creditExemptTokens
                modelsMap[row.model] = acc
            }
        }

        let apiDenom = apiPriced + apiUnpriced
        let creditDenom = creditPriced + creditUnpriced
        let estimatedCostUSD: Double? = (apiDenom + apiNotApplicable == 0) ? 0 : (apiPriced > 0 ? apiUSD : nil)
        let estimatedCredits: Double? = (creditDenom == 0) ? 0 : (creditPriced > 0 ? creditsValue : nil)
        let apiCoverage = apiDenom > 0 ? Double(apiPriced) / Double(apiDenom) * 100 : 100
        let creditCoverage = creditDenom > 0 ? Double(creditPriced) / Double(creditDenom) * 100 : 100

        var models: [UsageModelBreakdown] = []
        models.reserveCapacity(modelsMap.count)
        for (model, acc) in modelsMap {
            let apiTotal = acc.apiPriced + acc.apiUnpriced + acc.apiNotApplicable
            let rowAPICost: Double? = apiTotal == 0 ? 0 : (acc.apiPriced > 0 ? acc.apiUSD : nil)
            let creditTotal = acc.creditPriced + acc.creditUnpriced
            let rowCredits: Double? = creditTotal == 0 ? 0 : (acc.creditPriced > 0 ? acc.creditsValue : nil)
            models.append(UsageModelBreakdown(
                model: model,
                canonicalModel: acc.canonicalModel,
                inputTokens: acc.inputTokens,
                cachedInputTokens: acc.cachedInputTokens,
                cacheWriteInputTokens: acc.cacheWriteInputTokens,
                outputTokens: acc.outputTokens,
                totalTokens: acc.totalTokens,
                estimatedCostUSD: rowAPICost,
                apiPricedTokens: acc.apiPriced,
                apiUnpricedTokens: acc.apiUnpriced,
                apiNotApplicableTokens: acc.apiNotApplicable,
                estimatedCredits: rowCredits,
                creditPricedTokens: acc.creditPriced,
                creditUnpricedTokens: acc.creditUnpriced,
                creditExemptTokens: acc.creditExempt
            ))
        }
        models.sort { $0.totalTokens == $1.totalTokens ? $0.model < $1.model : $0.totalTokens > $1.totalTokens }

        return AccountUsageBreakdown(
            id: id,
            title: title,
            subtitle: subtitle,
            isAllAccounts: isAllAccounts,
            isPrimary: isPrimary,
            totalTokens: totalTokens,
            inputTokens: inputTokens,
            cachedInputTokens: cachedInputTokens,
            cacheWriteInputTokens: cacheWriteInputTokens,
            outputTokens: outputTokens,
            eventCount: eventCount,
            hasIncompleteBreakdown: hasIncompleteBreakdown,
            estimatedCostUSD: estimatedCostUSD,
            apiCoveragePercent: apiCoverage,
            apiPricedTokens: apiPriced,
            apiUnpricedTokens: apiUnpriced,
            apiNotApplicableTokens: apiNotApplicable,
            estimatedCredits: estimatedCredits,
            creditCoveragePercent: creditCoverage,
            creditPricedTokens: creditPriced,
            creditUnpricedTokens: creditUnpriced,
            creditExemptTokens: creditExempt,
            models: models
        )
    }
}
