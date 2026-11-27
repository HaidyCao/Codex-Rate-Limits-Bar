import Foundation

/// Work stays off the main actor. Tests can hold and release each lane explicitly.
protocol RefreshExecuting: Sendable {
    func execute(_ lane: RefreshLane, work: @escaping @Sendable () -> Void)
}

struct DispatchRefreshExecutor: RefreshExecuting {
    private let official = DispatchQueue(label: "local.codex.rate-limits-bar.rate-limits", qos: .utility, autoreleaseFrequency: .workItem)
    private let local = DispatchQueue(label: "local.codex.rate-limits-bar.local-usage", qos: .utility, autoreleaseFrequency: .workItem)

    func execute(_ lane: RefreshLane, work: @escaping @Sendable () -> Void) {
        (lane == .official ? official : local).async(execute: work)
    }
}

struct AccountWeeklyQuotaTarget: Sendable {
    let codexHome: String
    let sourceHomes: [String]
    let weeklyWindow: RateLimitWindow
    let accountContext: CodexAccountContext?
    let quotaSampleAt: Date?
}

struct LocalUsageRequest: Sendable {
    let weeklyWindow: RateLimitWindow?
    let accountContext: CodexAccountContext?
    let quotaSampleAt: Date?
    let rebuild: Bool
    var primarySourceHomes: [String] = []
    var additionalWeeklyTargets: [AccountWeeklyQuotaTarget] = []
}

struct LocalUsageUpdate: Sendable {
    let snapshot: LocalUsageSnapshot
    let homeBreakdowns: [HomeUsageBreakdown]
    var accountWeeklyQuotaCosts: [String: WeeklyQuotaCostEstimate] = [:]
}

struct UsageRefreshServices: Sendable {
    let identity: @Sendable () -> String
    var secondaryIdentity: @Sendable () -> String = { "" }
    let official: @Sendable (RefreshCancellation) throws -> OfficialUsageUpdate
    let local: @Sendable (LocalUsageRequest, RefreshCancellation) throws -> LocalUsageSnapshot
    var localWithBreakdowns: (@Sendable (LocalUsageRequest, RefreshCancellation) throws -> LocalUsageUpdate)? = nil
    let history: @Sendable (RateLimitWindow, Bool, CodexAccountContext?) -> QuotaMonitorSnapshot
    var acknowledgeAlert: @Sendable (QuotaAlertEvent) -> String? = { _ in nil }
    var localHomeCount = 1

    static func live() -> Self {
        let monitor = QuotaMonitor()
        return Self(identity: { CodexBackend.currentRefreshIdentity() },
            official: { OfficialUsageUpdate(try CodexBackend.readRateLimits(cancellation: $0)) },
            local: { request, cancellation in
                try CodexBackend.readLocalTokenUsage(weeklyWindow: request.weeklyWindow, accountContext: request.accountContext,
                    rebuild: request.rebuild, quotaSampleAt: request.quotaSampleAt, cancellation: cancellation)
            },
            history: { monitor.update(window: $0, alertsEnabled: $1, accountContext: $2) },
            acknowledgeAlert: { monitor.acknowledge($0) })
    }

    static func live(selection: CodexHomeSelection) -> Self {
        let session = SelectedCodexSession(selection: selection)
        return Self(identity: { session.identity },
            secondaryIdentity: { session.secondaryIdentity },
            official: { try session.official($0) },
            local: { try session.local($0, cancellation: $1) },
            localWithBreakdowns: { try session.localWithBreakdowns($0, cancellation: $1) },
            history: { session.monitor.update(window: $0, alertsEnabled: $1, accountContext: $2) },
            acknowledgeAlert: { session.monitor.acknowledge($0) }, localHomeCount: selection.localHomes.count)
    }
}

private final class LockedResults<Element>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [Element]

    init(repeating value: Element, count: Int) {
        storage = Array(repeating: value, count: count)
    }

    func set(_ value: Element, at index: Int) {
        lock.lock()
        storage[index] = value
        lock.unlock()
    }

    func get(at index: Int) -> Element {
        lock.lock()
        defer { lock.unlock() }
        return storage[index]
    }
}

/// Each desktop selection owns a scanner with fixed roots and an account-scoped cache.
final class SelectedCodexSession: @unchecked Sendable {
    private let selection: CodexHomeSelection
    private let baseEnvironment: [String: String]
    private let environment: [String: String]
    private let home: URL
    private let scanner: LocalUsageScanner
    private let officialReader: @Sendable (String) throws -> RateLimitPayload
    let monitor: QuotaMonitor

    init(selection: CodexHomeSelection, environment: [String: String] = ProcessInfo.processInfo.environment,
         home: URL = FileManager.default.homeDirectoryForCurrentUser, monitor: QuotaMonitor = QuotaMonitor(),
         now: @escaping () -> Date = Date.init, calendar: Calendar = .autoupdatingCurrent,
         officialReader: (@Sendable (String) throws -> RateLimitPayload)? = nil) {
        self.selection = selection
        self.baseEnvironment = environment
        self.environment = selection.environment(overriding: environment)
        self.home = home
        self.monitor = monitor
        let selectedEnvironment = self.environment
        let baseEnvCopy = environment
        self.officialReader = officialReader ?? { homePath in
            let homeEnv = selection.environment(forHome: homePath, overriding: baseEnvCopy)
            return try OfficialUsageClient(sourceProvider: {
                CodexAccountSource(environment: homeEnv, home: home)
            }).readAccountPayload(includeUsage: false)
        }
        scanner = LocalUsageScanner(rootURLs: selection.localRoots, calendar: calendar, now: now,
            cacheFileURL: LocalUsagePaths.localUsageCacheURL(environment: selectedEnvironment, home: home),
            weeklyRootURLs: selection.weeklyRoots, allowMissingRoots: true,
            pricingProvider: { PricingCatalog.load(environment: selectedEnvironment) })
    }

    private var source: CodexAccountSource { CodexAccountSource(environment: environment, home: home) }
    var identity: String {
        CodexAccountContext.digest([selection.identity, CodexAccountSource.cachedRefreshIdentity(environment: environment, home: home)])
    }

    var secondaryIdentity: String {
        let activePath = CodexPaths.canonical(URL(fileURLWithPath: selection.activeHome)).path
        let secondaryHomes = selection.localHomes
            .map { CodexPaths.canonical(URL(fileURLWithPath: $0)).path }
            .filter { $0 != activePath }
            .sorted()
        guard !secondaryHomes.isEmpty else { return "" }
        let components = secondaryHomes.map { path in
            let env = selection.environment(forHome: path, overriding: baseEnvironment)
            return CodexAccountSource.cachedRefreshIdentity(environment: env, home: home)
        }
        return CodexAccountContext.digest(components)
    }

    func official(_ cancellation: RefreshCancellation) throws -> OfficialUsageUpdate {
        try RefreshWork.$cancellation.withValue(cancellation) {
            let targets = AccountQuotaDeduplicator.planTargets(selection: selection, environment: baseEnvironment, home: home)
            guard let primaryTarget = targets.first else {
                return OfficialUsageUpdate(try officialReader(selection.activeHome))
            }
            let secondaryTargets = Array(targets.dropFirst())
            if secondaryTargets.isEmpty {
                let payload = try officialReader(primaryTarget.codexHome)
                return OfficialUsageUpdate(payload, primarySourceHomes: primaryTarget.sourceHomes)
            }

            let results = LockedResults<Result<RateLimitPayload, Error>?>(repeating: nil, count: targets.count)
            let group = DispatchGroup()
            let semaphore = DispatchSemaphore(value: 3)
            let queue = DispatchQueue(label: "local.codex.rate-limits-bar.multi-account-official", qos: .utility, attributes: .concurrent)
            let reader = officialReader

            for (index, target) in targets.enumerated() {
                group.enter()
                queue.async {
                    semaphore.wait()
                    defer {
                        semaphore.signal()
                        group.leave()
                    }
                    let outcome = Result {
                        try RefreshWork.$cancellation.withValue(cancellation) {
                            try cancellation.check()
                            return try reader(target.codexHome)
                        }
                    }
                    results.set(outcome, at: index)
                }
            }
            group.wait()

            let primaryResult = results.get(at: 0) ?? .failure(RuntimeError("Primary account refresh did not complete."))
            let primaryPayload = try primaryResult.get()
            let primarySnapshot = AccountQuotaSnapshot(
                codexHome: primaryTarget.codexHome,
                sourceHomes: primaryTarget.sourceHomes,
                isPrimary: true,
                accountContext: primaryPayload.accountContext,
                planType: primaryPayload.selectedRateLimit?.planType,
                weeklyWindow: primaryPayload.selectedRateLimit?.weeklyWindow,
                credits: primaryPayload.selectedRateLimit?.credits,
                resetCredits: primaryPayload.resetCredits,
                quotaFreshness: primaryPayload.refresh?.quota,
                creditsFreshness: primaryPayload.refresh?.credits,
                resetCreditsFreshness: primaryPayload.refresh?.resetCredits,
                error: primaryPayload.rateLimitError
            )

            var secondarySnapshots: [AccountQuotaSnapshot] = []
            secondarySnapshots.reserveCapacity(secondaryTargets.count)
            let attemptedAt = Date()
            for (offset, target) in secondaryTargets.enumerated() {
                let outcome = results.get(at: offset + 1) ?? .failure(RuntimeError("Account refresh did not complete."))
                switch outcome {
                case .success(let payload):
                    secondarySnapshots.append(AccountQuotaSnapshot(
                        codexHome: target.codexHome,
                        sourceHomes: target.sourceHomes,
                        isPrimary: false,
                        accountContext: payload.accountContext,
                        planType: payload.selectedRateLimit?.planType,
                        weeklyWindow: payload.selectedRateLimit?.weeklyWindow,
                        credits: payload.selectedRateLimit?.credits,
                        resetCredits: payload.resetCredits,
                        quotaFreshness: payload.refresh?.quota,
                        creditsFreshness: payload.refresh?.credits,
                        resetCreditsFreshness: payload.refresh?.resetCredits,
                        error: payload.rateLimitError
                    ))
                case .failure(let error):
                    let message = UsageRefreshController.normalizedErrorText(error)
                    let failed = RefreshCoordinator.oneShot(
                        Dictionary(uniqueKeysWithValues: RefreshLane.official.sources.map { ($0, RefreshOutcome(.failed, error: message)) }),
                        attemptedAt: attemptedAt,
                        now: Date()
                    )
                    secondarySnapshots.append(AccountQuotaSnapshot(
                        codexHome: target.codexHome,
                        sourceHomes: target.sourceHomes,
                        isPrimary: false,
                        accountContext: nil,
                        weeklyWindow: nil,
                        credits: nil,
                        resetCredits: nil,
                        quotaFreshness: failed.quota,
                        creditsFreshness: failed.credits,
                        resetCreditsFreshness: failed.resetCredits,
                        error: message
                    ))
                }
            }

            let deduped = AccountQuotaDeduplicator.deduplicateResults(primary: primarySnapshot, secondaries: secondarySnapshots)
            return OfficialUsageUpdate(
                primaryPayload,
                primarySourceHomes: deduped.primary.sourceHomes,
                additionalAccounts: deduped.additional
            )
        }
    }

    func local(_ request: LocalUsageRequest, cancellation: RefreshCancellation) throws -> LocalUsageSnapshot {
        try localWithBreakdowns(request, cancellation: cancellation).snapshot
    }

    func localWithBreakdowns(_ request: LocalUsageRequest, cancellation: RefreshCancellation) throws -> LocalUsageUpdate {
        let current = source
        let context = request.accountContext
        let matches = context?.accountKey != nil && context?.accountKey == current.identityKey
            && context?.codexHome == current.codexHome.path
        if context?.accountKey != nil && !matches { throw RuntimeError("Codex account changed before scanning; retry the request.") }
        let primaryWeeklyRoots: [URL]?
        if !request.primarySourceHomes.isEmpty {
            primaryWeeklyRoots = request.primarySourceHomes.flatMap { homePath in
                ["sessions", "archived_sessions"].map {
                    CodexPaths.canonical(URL(fileURLWithPath: homePath).appendingPathComponent($0))
                }
            }
        } else {
            primaryWeeklyRoots = nil
        }
        return try scanner.snapshotWithBreakdowns(
            weeklyWindow: matches ? request.weeklyWindow : nil,
            accountContext: context,
            invalidateWeeklyObservation: context != nil && !matches,
            rebuild: request.rebuild,
            quotaSampleAt: matches ? request.quotaSampleAt : nil,
            primaryWeeklyRootURLs: primaryWeeklyRoots,
            additionalWeeklyTargets: request.additionalWeeklyTargets,
            cancellation: cancellation,
            validateCommit: { current.matches(self.source) }
        )
    }
}

struct OfficialUsageUpdate: Sendable {
    let weekly: RateLimitWindow?
    let planType: String?
    let error: String?
    let credits: CreditsSnapshot?
    let accountContext: CodexAccountContext?
    let primarySourceHomes: [String]
    let resetCredits: ResetCreditsSnapshot?
    var additionalAccounts: [AccountQuotaSnapshot]
    let sampledAt: Date?
    let outcomes: [RefreshSource: RefreshOutcome]

    init(
        _ payload: RateLimitPayload,
        primarySourceHomes: [String] = [],
        additionalAccounts: [AccountQuotaSnapshot] = []
    ) {
        weekly = payload.selectedRateLimit?.weeklyWindow
        planType = payload.selectedRateLimit?.planType
        error = payload.rateLimitError
        credits = payload.selectedRateLimit?.credits
        accountContext = payload.accountContext
        self.primarySourceHomes = primarySourceHomes.isEmpty
            ? (payload.accountContext.map { [$0.codexHome] } ?? [])
            : primarySourceHomes
        resetCredits = payload.resetCredits
        self.additionalAccounts = additionalAccounts
        sampledAt = RefreshOutcome.date(payload.fetchedAtIso)
        outcomes = RefreshOutcome.official(payload)
    }
}
