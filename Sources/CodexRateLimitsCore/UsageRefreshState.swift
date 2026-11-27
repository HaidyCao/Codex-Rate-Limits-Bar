import Foundation

/// Retained values belong to the active account context plus deduplicated checked accounts.
/// Only the controller mutates this state.
public struct UsageRefreshState: Sendable {
    public internal(set) var accountContext: CodexAccountContext?
    public internal(set) var primarySourceHomes: [String] = []
    public internal(set) var planType: String?
    public internal(set) var weeklyWindow: RateLimitWindow?
    public internal(set) var quotaSampleAt: Date?
    public internal(set) var credits: CreditsSnapshot?
    public internal(set) var resetCredits: ResetCreditsSnapshot?
    public internal(set) var additionalAccounts: [AccountQuotaSnapshot] = []
    public internal(set) var localUsage: LocalUsageSnapshot?
    public internal(set) var homeUsageBreakdowns: [HomeUsageBreakdown] = []
    public internal(set) var accountWeeklyQuotaCosts: [String: WeeklyQuotaCostEstimate] = [:]
    public internal(set) var quotaForecast: QuotaForecast?
    public internal(set) var quotaMonitorError: String?
    public internal(set) var quotaAlertError: String?

    public var weeklyRemaining: Int? { weeklyWindow?.remainingPercent }
    public var resetAvailableCount: Int? { resetCredits?.availableCount }

    public var matchingWeeklyQuotaCost: WeeklyQuotaCostEstimate? {
        guard let resetDate = weeklyWindow?.resetDate, let estimate = localUsage?.weeklyQuotaCost,
              let scope = accountContext?.scopeKey, estimate.accountScopeKey == scope else { return nil }
        return estimate.windowEndIso == SharedFormatters.iso8601String(from: resetDate) ? estimate : nil
    }

    public func matchingWeeklyQuotaCost(for account: AccountQuotaSnapshot) -> WeeklyQuotaCostEstimate? {
        if account.isPrimary {
            return matchingWeeklyQuotaCost
        }
        guard let resetDate = account.weeklyWindow?.resetDate,
              let estimate = accountWeeklyQuotaCosts[account.codexHome] else { return nil }
        if let scope = account.accountContext?.scopeKey, let estScope = estimate.accountScopeKey, scope != estScope {
            return nil
        }
        return estimate.windowEndIso == SharedFormatters.iso8601String(from: resetDate) ? estimate : nil
    }

    public func allAccounts(primaryFreshness: RefreshSnapshot) -> [AccountQuotaSnapshot] {
        let primaryHome = accountContext?.codexHome ?? primarySourceHomes.first ?? ""
        let homes = primarySourceHomes.isEmpty ? (primaryHome.isEmpty ? [] : [primaryHome]) : primarySourceHomes
        let primary = AccountQuotaSnapshot(
            codexHome: primaryHome,
            sourceHomes: homes,
            isPrimary: true,
            accountContext: accountContext,
            planType: planType,
            weeklyWindow: weeklyWindow,
            credits: credits,
            resetCredits: resetCredits,
            quotaFreshness: primaryFreshness.quota,
            creditsFreshness: primaryFreshness.credits,
            resetCreditsFreshness: primaryFreshness.resetCredits,
            error: primaryFreshness.quota.error,
            forecast: quotaForecast,
            weeklyQuotaCost: matchingWeeklyQuotaCost
        )
        let enrichedAdditional = additionalAccounts.map { account in
            let cost = matchingWeeklyQuotaCost(for: account)
            guard cost != nil else { return account }
            return AccountQuotaSnapshot(
                codexHome: account.codexHome,
                sourceHomes: account.sourceHomes,
                isPrimary: false,
                accountContext: account.accountContext,
                planType: account.planType,
                weeklyWindow: account.weeklyWindow,
                credits: account.credits,
                resetCredits: account.resetCredits,
                quotaFreshness: account.quotaFreshness,
                creditsFreshness: account.creditsFreshness,
                resetCreditsFreshness: account.resetCreditsFreshness,
                error: account.error,
                forecast: account.forecast,
                weeklyQuotaCost: cost
            )
        }
        return [primary] + enrichedAdditional
    }

    public func accountGroups(primaryFreshness: RefreshSnapshot) -> [AccountQuotaGroup] {
        AccountQuotaDeduplicator.groupByEmail(allAccounts(primaryFreshness: primaryFreshness))
    }

    public func usageBreakdownReport(
        primaryFreshness: RefreshSnapshot,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> AccountUsageBreakdownReport {
        AccountUsageBreakdownBuilder.build(
            accounts: allAccounts(primaryFreshness: primaryFreshness),
            homeBreakdowns: homeUsageBreakdowns,
            localUsage: localUsage,
            home: home
        )
    }
}
