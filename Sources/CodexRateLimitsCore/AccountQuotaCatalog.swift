import Foundation

/// Per-account official quota, balance, and reset-credit snapshot for menu and status-bar display.
public struct AccountQuotaSnapshot: Sendable {
    public let codexHome: String
    public let sourceHomes: [String]
    public let isPrimary: Bool
    public let accountContext: CodexAccountContext?
    public let planType: String?
    public let weeklyWindow: RateLimitWindow?
    public let credits: CreditsSnapshot?
    public let resetCredits: ResetCreditsSnapshot?
    public let quotaFreshness: DataFreshness?
    public let creditsFreshness: DataFreshness?
    public let resetCreditsFreshness: DataFreshness?
    public let error: String?
    public let forecast: QuotaForecast?
    public let weeklyQuotaCost: WeeklyQuotaCostEstimate?

    public init(
        codexHome: String,
        sourceHomes: [String],
        isPrimary: Bool,
        accountContext: CodexAccountContext?,
        planType: String? = nil,
        weeklyWindow: RateLimitWindow?,
        credits: CreditsSnapshot?,
        resetCredits: ResetCreditsSnapshot?,
        quotaFreshness: DataFreshness?,
        creditsFreshness: DataFreshness?,
        resetCreditsFreshness: DataFreshness?,
        error: String?,
        forecast: QuotaForecast? = nil,
        weeklyQuotaCost: WeeklyQuotaCostEstimate? = nil
    ) {
        self.codexHome = codexHome
        self.sourceHomes = sourceHomes.isEmpty ? [codexHome] : sourceHomes
        self.isPrimary = isPrimary
        self.accountContext = accountContext
        self.planType = planType
        self.weeklyWindow = weeklyWindow
        self.credits = credits
        self.resetCredits = resetCredits
        self.quotaFreshness = quotaFreshness
        self.creditsFreshness = creditsFreshness
        self.resetCreditsFreshness = resetCreditsFreshness
        self.error = error
        self.forecast = forecast
        self.weeklyQuotaCost = weeklyQuotaCost
    }

    public var weeklyRemaining: Int? { weeklyWindow?.remainingPercent }
    public var resetAvailableCount: Int? { resetCredits?.availableCount }
}

/// Visual card grouping: accounts sharing an email but holding distinct quota pools
/// (for example Personal Pro vs Team workspace) stay grouped in one card instead of duplicating headers.
public struct AccountQuotaGroup: Sendable {
    public let id: String
    public let title: String
    public let accounts: [AccountQuotaSnapshot]

    public init(id: String, title: String, accounts: [AccountQuotaSnapshot]) {
        self.id = id
        self.title = title
        self.accounts = accounts
    }

    public var isPrimaryGroup: Bool { accounts.contains(where: \.isPrimary) }
}

/// Deduplicates checked Codex homes before and after official API calls while keeping the active home primary.
public enum AccountQuotaDeduplicator {
    struct Target: Equatable, Sendable {
        let codexHome: String
        var sourceHomes: [String]
        let isPrimary: Bool
        let identityKey: String?
    }

    /// Stage 1: deduplicate checked folders by local file-backed identity before launching any app-server.
    /// Log-only folders (no `auth.json` when using file credentials) are skipped from official quota queries.
    static func planTargets(
        selection: CodexHomeSelection,
        environment: [String: String],
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [Target] {
        let activePath = CodexPaths.canonical(URL(fileURLWithPath: selection.activeHome)).path
        let primarySource = CodexAccountSource(environment: selection.environment(forHome: activePath, overriding: environment), home: home)
        let primaryKey = primarySource.deduplicationKey ?? primarySource.identityKey
        var targets: [Target] = [
            Target(codexHome: activePath, sourceHomes: [activePath], isPrimary: true, identityKey: primaryKey)
        ]
        var indexByIdentity: [String: Int] = [:]
        if let primaryKey {
            indexByIdentity[primaryKey] = 0
        }

        let secondaryHomes = selection.localHomes
            .map { CodexPaths.canonical(URL(fileURLWithPath: $0)).path }
            .filter { $0 != activePath }
            .sorted()

        for path in secondaryHomes {
            let candidate = CodexHomeDiscovery.candidate(URL(fileURLWithPath: path))
            guard candidate.isAvailable else { continue }
            let env = selection.environment(forHome: path, overriding: environment)
            let source = CodexAccountSource(environment: env, home: home)
            // Skip pure log-archive folders with no credentials configured.
            if source.usesFileCredentials && !candidate.hasAuthentication {
                continue
            }
            let key = source.deduplicationKey ?? source.identityKey
            if let key {
                if let existingIndex = indexByIdentity[key] {
                    if !targets[existingIndex].sourceHomes.contains(path) {
                        targets[existingIndex].sourceHomes.append(path)
                    }
                    continue
                }
                indexByIdentity[key] = targets.count
            }
            targets.append(Target(codexHome: path, sourceHomes: [path], isPrimary: false, identityKey: key))
        }
        return targets
    }

    /// Stage 2: deduplicate fetched snapshots representing the same quota pool.
    /// Merges when:
    /// 1. Same `(accountKey, limitID)`;
    /// 2. Same `(normalizedEmail, limitID)` and at least one side lacks a local `accountKey`
    ///    (e.g. mixing file credentials with Keychain/`auto`), unless both clearly report distinct quota pools;
    /// 3. Same `(normalizedEmail, limitID)` and identical observed quota-pool fingerprint
    ///    (same plan, reset timestamp, used %, and credits balance).
    static func deduplicateResults(
        primary: AccountQuotaSnapshot,
        secondaries: [AccountQuotaSnapshot]
    ) -> (primary: AccountQuotaSnapshot, additional: [AccountQuotaSnapshot]) {
        var currentPrimary = primary
        var additional: [AccountQuotaSnapshot] = []

        for item in secondaries {
            if isSameQuotaPool(currentPrimary, item) {
                currentPrimary = merge(preferred: currentPrimary, duplicate: item, keepPrimary: true)
                continue
            }
            if let existingIndex = additional.firstIndex(where: { isSameQuotaPool($0, item) }) {
                let existing = additional[existingIndex]
                let preferItem = existing.weeklyWindow == nil && item.weeklyWindow != nil
                additional[existingIndex] = preferItem
                    ? merge(preferred: item, duplicate: existing, keepPrimary: false)
                    : merge(preferred: existing, duplicate: item, keepPrimary: false)
                continue
            }
            additional.append(item)
        }
        return (currentPrimary, additional)
    }

    /// Groups deduplicated accounts by normalized email so distinct workspaces under the same
    /// email render together inside one card, while distinct emails stay separate cards.
    public static func groupByEmail(
        _ accounts: [AccountQuotaSnapshot],
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [AccountQuotaGroup] {
        var groups: [(id: String, title: String, accounts: [AccountQuotaSnapshot])] = []
        var indexByEmail: [String: Int] = [:]

        for account in accounts {
            if let email = normalizedEmail(for: account) {
                if let index = indexByEmail[email] {
                    groups[index].accounts.append(account)
                } else {
                    let displayEmail = account.accountContext?.accountLabel?.trimmingCharacters(in: .whitespacesAndNewlines) ?? email
                    indexByEmail[email] = groups.count
                    groups.append((id: "email:\(email)", title: displayEmail, accounts: [account]))
                }
            } else {
                let title = AccountTagFormatter.displayTitle(for: account, home: home)
                groups.append((id: "home:\(account.codexHome)", title: title, accounts: [account]))
            }
        }
        return groups.map { AccountQuotaGroup(id: $0.id, title: $0.title, accounts: $0.accounts) }
    }

    private static func isSameQuotaPool(_ lhs: AccountQuotaSnapshot, _ rhs: AccountQuotaSnapshot) -> Bool {
        guard let leftCtx = lhs.accountContext, let rightCtx = rhs.accountContext else { return false }
        guard leftCtx.limitID == rightCtx.limitID else { return false }

        if let leftKey = leftCtx.accountKey, !leftKey.isEmpty,
           let rightKey = rightCtx.accountKey, !rightKey.isEmpty,
           leftKey == rightKey {
            return true
        }

        guard let leftEmail = normalizedEmail(for: lhs),
              let rightEmail = normalizedEmail(for: rhs),
              leftEmail == rightEmail else {
            return false
        }

        // At least one side lacks a file-backed accountKey (e.g. keyring/auto or legacy auth):
        // treat as the same pool unless both explicitly returned conflicting quota fingerprints.
        let leftHasKey = leftCtx.accountKey?.isEmpty == false
        let rightHasKey = rightCtx.accountKey?.isEmpty == false
        if !leftHasKey || !rightHasKey {
            return !hasConflictingQuotaPool(lhs, rhs)
        }

        // Both sides have distinct file-backed accountKeys under the same email (typically different workspaces).
        // Still merge if both returned an identical concrete quota-pool fingerprint (same plan, reset, usage, balance),
        // which guards against mismatched local auth metadata pointing at the exact same backend quota pool.
        return hasIdenticalConcreteQuotaPool(lhs, rhs)
    }

    private static func hasConflictingQuotaPool(_ lhs: AccountQuotaSnapshot, _ rhs: AccountQuotaSnapshot) -> Bool {
        if let lp = normalizedPlan(lhs.planType), let rp = normalizedPlan(rhs.planType), lp != rp {
            return true
        }
        if let lw = lhs.weeklyWindow, let rw = rhs.weeklyWindow {
            if let lr = lw.resetsAt, let rr = rw.resetsAt, abs(lr - rr) > 120 {
                return true
            }
            if abs(lw.usedPercent - rw.usedPercent) > 5 {
                return true
            }
        }
        if let lc = lhs.credits, let rc = rhs.credits {
            if lc.unlimited != rc.unlimited { return true }
            if let lb = lc.balance.flatMap(Double.init), let rb = rc.balance.flatMap(Double.init), abs(lb - rb) > 1.0 {
                return true
            }
        }
        return false
    }

    private static func hasIdenticalConcreteQuotaPool(_ lhs: AccountQuotaSnapshot, _ rhs: AccountQuotaSnapshot) -> Bool {
        guard lhs.error == nil, rhs.error == nil else { return false }
        guard let lw = lhs.weeklyWindow, let rw = rhs.weeklyWindow else { return false }
        if normalizedPlan(lhs.planType) != normalizedPlan(rhs.planType) { return false }
        guard lw.usedPercent == rw.usedPercent else { return false }
        let resetMatches: Bool
        if let lr = lw.resetsAt, let rr = rw.resetsAt {
            resetMatches = abs(lr - rr) <= 60
        } else if let lr = lw.resetsAtIso, let rr = rw.resetsAtIso {
            resetMatches = lr == rr
        } else {
            resetMatches = false
        }
        guard resetMatches else { return false }
        return creditsSignature(lhs.credits) == creditsSignature(rhs.credits)
    }

    private static func creditsSignature(_ credits: CreditsSnapshot?) -> String {
        guard let credits else { return "none" }
        if credits.unlimited { return "unlimited" }
        if let value = credits.balance.flatMap(Double.init), value.isFinite {
            return String(format: "%.2f", value)
        }
        return credits.balance ?? "nil"
    }

    private static func normalizedEmail(for snapshot: AccountQuotaSnapshot) -> String? {
        guard let email = snapshot.accountContext?.accountLabel?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !email.isEmpty else { return nil }
        return email
    }

    private static func normalizedPlan(_ planType: String?) -> String? {
        guard let raw = planType?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !raw.isEmpty else {
            return nil
        }
        return raw
    }

    private static func merge(
        preferred: AccountQuotaSnapshot,
        duplicate: AccountQuotaSnapshot,
        keepPrimary: Bool
    ) -> AccountQuotaSnapshot {
        var mergedHomes = preferred.sourceHomes
        for path in duplicate.sourceHomes where !mergedHomes.contains(path) {
            mergedHomes.append(path)
        }
        return AccountQuotaSnapshot(
            codexHome: preferred.codexHome,
            sourceHomes: mergedHomes,
            isPrimary: keepPrimary || preferred.isPrimary,
            accountContext: preferred.accountContext ?? duplicate.accountContext,
            planType: preferred.planType ?? duplicate.planType,
            weeklyWindow: preferred.weeklyWindow ?? duplicate.weeklyWindow,
            credits: preferred.credits ?? duplicate.credits,
            resetCredits: preferred.resetCredits ?? duplicate.resetCredits,
            quotaFreshness: preferred.quotaFreshness ?? duplicate.quotaFreshness,
            creditsFreshness: preferred.creditsFreshness ?? duplicate.creditsFreshness,
            resetCreditsFreshness: preferred.resetCreditsFreshness ?? duplicate.resetCreditsFreshness,
            error: preferred.error,
            forecast: preferred.forecast ?? duplicate.forecast,
            weeklyQuotaCost: preferred.weeklyQuotaCost ?? duplicate.weeklyQuotaCost
        )
    }
}

/// Formats readable card titles, workspace labels, and concise, guaranteed-unique status-bar tags.
public enum AccountTagFormatter {
    public static func displayPath(_ path: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String {
        let prefix = CodexPaths.canonical(home).path + "/"
        return path.hasPrefix(prefix) ? "~/" + path.dropFirst(prefix.count) : path
    }

    public static func displayTitle(
        for account: AccountQuotaSnapshot,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> String {
        if let label = account.accountContext?.accountLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty {
            return label
        }
        if !account.codexHome.isEmpty {
            return displayPath(account.codexHome, home: home)
        }
        return AppText.usageTitle
    }

    public static func formattedPlanName(_ planType: String?) -> String? {
        guard let raw = planType?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        switch raw.lowercased() {
        case "pro": return "Pro"
        case "plus": return "Plus"
        case "team": return "Team"
        case "business": return "Business"
        case "enterprise": return "Enterprise"
        case "free": return "Free"
        case "edu": return "Edu"
        case "go": return "Go"
        default:
            return raw.prefix(1).uppercased() + raw.dropFirst()
        }
    }

    /// Concise label for each workspace sub-section inside a same-email grouped card (e.g. `Pro · .codex`).
    public static func workspaceTitle(
        for account: AccountQuotaSnapshot,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> String {
        let folder = account.codexHome.isEmpty ? nil : URL(fileURLWithPath: account.codexHome).lastPathComponent
        let plan = formattedPlanName(account.planType)
        switch (plan, folder) {
        case let (plan?, folder?): return "\(plan) · \(folder)"
        case let (plan?, nil): return plan
        case let (nil, folder?): return folder
        case (nil, nil): return AppText.usageTitle
        }
    }

    /// Produces short (<=4 char), recognizable, strictly distinct tags for the menu bar.
    public static func statusBarTags(
        for accounts: [AccountQuotaSnapshot],
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [String] {
        guard !accounts.isEmpty else { return [] }

        let emailLocals = accounts.map { emailLocalTag($0.accountContext?.accountLabel) }
        let emailDomains = accounts.map { emailDomainTag($0.accountContext?.accountLabel) }
        let planTags = accounts.map { planShortTag($0.planType) }
        let folderTags = accounts.map { folderShortTag($0.codexHome, home: home) }

        var localCounts: [String: Int] = [:]
        for tag in emailLocals.compactMap({ $0?.lowercased() }) {
            localCounts[tag, default: 0] += 1
        }
        var planCounts: [String: Int] = [:]
        for tag in planTags.compactMap({ $0?.lowercased() }) {
            planCounts[tag, default: 0] += 1
        }

        var tags: [String] = []
        tags.reserveCapacity(accounts.count)
        for index in accounts.indices {
            let local = emailLocals[index]
            let plan = planTags[index]
            let folder = folderTags[index]
            let domain = emailDomains[index]
            let candidate: String
            if let local, (localCounts[local.lowercased()] ?? 0) == 1 {
                candidate = local
            } else if let plan, (planCounts[plan.lowercased()] ?? 0) == 1 {
                candidate = plan
            } else if let folder {
                candidate = folder
            } else if let plan {
                candidate = plan
            } else if let domain {
                candidate = domain
            } else if let local {
                candidate = local
            } else {
                candidate = "A\(index + 1)"
            }
            tags.append(candidate)
        }

        // Guarantee strict case-insensitive uniqueness across all columns.
        var used: Set<String> = []
        var uniqueTags: [String] = []
        for (index, raw) in tags.enumerated() {
            let lower = raw.lowercased()
            if used.insert(lower).inserted {
                uniqueTags.append(raw)
                continue
            }
            let alternatives = [folderTags[index], planTags[index], emailDomains[index], emailLocals[index]].compactMap { $0 }
            if let alt = alternatives.first(where: { used.insert($0.lowercased()).inserted }) {
                uniqueTags.append(alt)
                continue
            }
            let stem = String(raw.prefix(2))
            var suffix = index + 1
            while !used.insert("\(stem)\(suffix)".lowercased()).inserted {
                suffix += 1
            }
            uniqueTags.append("\(stem)\(suffix)")
        }
        return uniqueTags
    }

    private static func planShortTag(_ planType: String?) -> String? {
        guard let formatted = formattedPlanName(planType) else { return nil }
        switch formatted.lowercased() {
        case "business": return "Biz"
        case "enterprise": return "Ent"
        default: return String(formatted.prefix(4))
        }
    }

    private static func emailLocalTag(_ email: String?) -> String? {
        guard let email = email?.trimmingCharacters(in: .whitespacesAndNewlines),
              let at = email.firstIndex(of: "@") else { return nil }
        let raw = String(email[..<at])
        let cleaned = raw.filter { $0.isLetter || $0.isNumber }
        guard !cleaned.isEmpty else { return nil }
        return String(cleaned.prefix(3))
    }

    private static func emailDomainTag(_ email: String?) -> String? {
        guard let email = email?.trimmingCharacters(in: .whitespacesAndNewlines),
              let at = email.firstIndex(of: "@") else { return nil }
        let host = email[email.index(after: at)...]
        let stem = host.split(separator: ".").first.map(String.init) ?? ""
        let cleaned = stem.filter { $0.isLetter || $0.isNumber }
        guard !cleaned.isEmpty else { return nil }
        return String(cleaned.prefix(3))
    }

    private static func folderShortTag(_ path: String, home: URL) -> String? {
        guard !path.isEmpty else { return nil }
        let name = URL(fileURLWithPath: path).lastPathComponent
        let lower = name.lowercased()
        if lower == ".codex" || lower == "codex" {
            return nil
        }
        let prefixes = [".codex-", ".codex_", "codex-", "codex_", "."]
        var stripped = name
        for prefix in prefixes where stripped.lowercased().hasPrefix(prefix) {
            stripped = String(stripped.dropFirst(prefix.count))
            break
        }
        let cleaned = stripped.filter { $0.isLetter || $0.isNumber }
        guard !cleaned.isEmpty else { return nil }
        return String(cleaned.prefix(4))
    }
}
