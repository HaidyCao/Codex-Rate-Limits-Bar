import Foundation

/// Owns refresh work and retained data independently of menu drawing and OS events.
@MainActor
public final class UsageRefreshController {
    public private(set) var state = UsageRefreshState()
    public var onChange: (() -> Void)?
    /// The adapter calls completion with nil only after the notification center
    /// accepts the request, or with an error when submission fails.
    public var onQuotaAlert: ((QuotaAlertRequest, @escaping @MainActor @Sendable (String?) -> Void) -> Void)?
    public var onCancelQuotaAlerts: (([String]) -> Void)?
    public var alertsEnabled = false {
        didSet {
            if !alertsEnabled {
                invalidateAlerts()
                state.quotaAlertError = nil
            }
        }
    }

    private var services: UsageRefreshServices
    private let executor: any RefreshExecuting
    private let now: @Sendable () -> Date
    private var coordinator: RefreshCoordinator
    private var operations: [Int: RefreshCancellation] = [:]
    private var suspended = false
    private var stopped = false
    private var activeAlerts: [String: ActiveQuotaAlert] = [:]
    private var lastNotifiedFreshness: [RefreshSource: FreshnessMarker] = [:]
    private var lastSecondaryIdentity = ""

    private struct FreshnessMarker: Equatable {
        let status: RefreshPhase
        let isStale: Bool
    }

    private func currentFreshnessMarkers(at time: Date) -> [RefreshSource: FreshnessMarker] {
        let snapshot = coordinator.snapshot(now: time)
        return Dictionary(uniqueKeysWithValues: RefreshSource.allCases.map {
            let value = snapshot[$0]
            return ($0, FreshnessMarker(status: value.status, isStale: value.isStale))
        })
    }

    private func notifyChange() {
        lastNotifiedFreshness = currentFreshnessMarkers(at: now())
        if let onChange { onChange() }
    }

    public convenience init() {
        self.init(services: .live(), executor: DispatchRefreshExecutor())
    }

    public convenience init(selection: CodexHomeSelection) {
        self.init(services: .live(selection: selection), executor: DispatchRefreshExecutor())
    }

    public func selectHomes(_ selection: CodexHomeSelection) {
        replaceServices(.live(selection: selection))
    }

    func replaceServices(_ replacement: UsageRefreshServices) {
        guard !stopped else { return }
        invalidateWork()
        services = replacement
        coordinator.setLocalHomeCount(replacement.localHomeCount)
        lastSecondaryIdentity = replacement.secondaryIdentity()
        for ticket in coordinator.changeAccount(to: replacement.identity(), now: now()) {
            operations[ticket.id]?.cancel()
        }
        state = UsageRefreshState()
        notifyChange()
        refresh()
    }

    init(services: UsageRefreshServices, executor: any RefreshExecuting,
         now: @escaping @Sendable () -> Date = Date.init) {
        self.services = services
        self.executor = executor
        self.now = now
        self.lastSecondaryIdentity = services.secondaryIdentity()
        coordinator = RefreshCoordinator(accountIdentity: services.identity(), localHomeCount: services.localHomeCount)
    }

    deinit { for operation in operations.values { operation.cancel() } }

    public var freshness: RefreshSnapshot { coordinator.snapshot(now: now()) }

    public func refresh() {
        refreshOfficial()
        refreshLocal()
    }

    public func heartbeat() {
        guard !stopped else { return }
        let secondaryChanged = synchronizeAccount()
        expireAlerts()
        let expired = coordinator.expire(now: now())
        for ticket in expired { operations[ticket.id]?.cancel() }
        refreshOfficial(reason: secondaryChanged ? .recovery : .timer)
        refreshLocal(reason: .timer)
        if !expired.isEmpty || currentFreshnessMarkers(at: now()) != lastNotifiedFreshness {
            notifyChange()
        }
    }

    public func sleep() {
        suspended = true
        invalidateWork()
        notifyChange()
    }

    public func wake() {
        suspended = false
        refreshOfficial(reason: .recovery)
        refreshLocal(reason: .recovery)
    }

    public func setNetworkAvailable(_ available: Bool) {
        let restored = coordinator.setNetworkAvailable(available)
        if restored { refreshOfficial(reason: .recovery) }
        notifyChange()
    }

    public func stop() {
        stopped = true
        invalidateWork()
    }

    private func invalidateWork() {
        invalidateAlerts()
        for lane in RefreshLane.allCases {
            if let ticket = coordinator.invalidate(lane, now: now()) { operations[ticket.id]?.cancel() }
        }
    }

    @discardableResult
    private func synchronizeAccount() -> Bool {
        let identity = services.identity()
        if identity != coordinator.accountIdentity {
            invalidateAlerts()
            lastSecondaryIdentity = services.secondaryIdentity()
            for ticket in coordinator.changeAccount(to: identity, now: now()) { operations[ticket.id]?.cancel() }
            state = UsageRefreshState()
            notifyChange()
            return false
        }
        let secondary = services.secondaryIdentity()
        guard secondary != lastSecondaryIdentity else { return false }
        lastSecondaryIdentity = secondary
        state.additionalAccounts = []
        notifyChange()
        return true
    }

    public func refreshOfficial(reason: RefreshReason = .manual) {
        guard !stopped else { return }
        synchronizeAccount()
        guard !suspended, let ticket = coordinator.request(.official, reason: reason, now: now()) else { return }
        let cancellation = RefreshCancellation(deadline: ticket.deadline, now: now)
        operations[ticket.id] = cancellation
        let services = services
        let alertsEnabled = alertsEnabled
        let clockNow = now
        notifyChange()
        executor.execute(.official) { [weak self] in
            let result = Result { () throws -> (OfficialUsageUpdate, QuotaMonitorSnapshot?) in
                try cancellation.check()
                guard ticket.accountIdentity == services.identity() else { throw RuntimeError("Account changed.") }
                var update = try services.official(cancellation)
                try cancellation.check()
                guard ticket.accountIdentity == services.identity() else { throw RuntimeError("Account changed.") }
                let history = update.weekly.map { services.history($0, alertsEnabled, update.accountContext) }
                let sampleTime = clockNow()
                update.additionalAccounts = update.additionalAccounts.map { account in
                    guard account.error == nil, let window = account.weeklyWindow else { return account }
                    let monitored = services.history(window, false, account.accountContext).forecast
                    let forecast = monitored ?? QuotaForecastEngine.forecast(window: window, samples: [], now: sampleTime)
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
                        forecast: forecast,
                        weeklyQuotaCost: account.weeklyQuotaCost
                    )
                }
                return (update, history)
            }
            DispatchQueue.main.async {
                self?.completeOfficial(ticket, result: result)
            }
        }
    }

    private func completeOfficial(_ ticket: RefreshTicket, result: Result<(OfficialUsageUpdate, QuotaMonitorSnapshot?), Error>) {
        synchronizeAccount()
        let outcomes: [RefreshSource: RefreshOutcome]
        let changedContext: Bool
        switch result {
        case .success(let value):
            outcomes = value.0.outcomes
            changedContext = state.accountContext != nil && state.accountContext != value.0.accountContext
        case .failure(let error):
            outcomes = Dictionary(uniqueKeysWithValues: RefreshLane.official.sources.map {
                ($0, RefreshOutcome(.failed, error: Self.normalizedErrorText(error)))
            })
            changedContext = false
        }
        let accepted = coordinator.complete(ticket, outcomes: outcomes, now: now(), resetHistory: changedContext)
        operations.removeValue(forKey: ticket.id)
        if accepted, case .success(let value) = result { applyOfficial(value.0, monitor: value.1) }
        notifyChange()
        refreshOfficial(reason: .timer)
    }

    public func refreshLocal(reason: RefreshReason = .manual) {
        guard !stopped else { return }
        synchronizeAccount()
        guard !suspended, let ticket = coordinator.request(.local, reason: reason, now: now()) else { return }
        let cancellation = RefreshCancellation(deadline: ticket.deadline, now: now)
        operations[ticket.id] = cancellation
        let services = services
        let additionalTargets: [AccountWeeklyQuotaTarget] = state.additionalAccounts.compactMap { account in
            guard account.error == nil, let window = account.weeklyWindow else { return nil }
            let sampleAt = account.quotaFreshness?.dataAtIso.flatMap(RefreshOutcome.date) ?? state.quotaSampleAt
            return AccountWeeklyQuotaTarget(
                codexHome: account.codexHome,
                sourceHomes: account.sourceHomes,
                weeklyWindow: window,
                accountContext: account.accountContext,
                quotaSampleAt: sampleAt
            )
        }
        let request = LocalUsageRequest(
            weeklyWindow: state.weeklyWindow,
            accountContext: state.accountContext,
            quotaSampleAt: state.quotaSampleAt,
            rebuild: ticket.rebuild,
            primarySourceHomes: state.primarySourceHomes,
            additionalWeeklyTargets: additionalTargets
        )
        notifyChange()
        executor.execute(.local) { [weak self] in
            let result = Result { () throws -> LocalUsageUpdate in
                try cancellation.check()
                guard ticket.accountIdentity == services.identity() else { throw RuntimeError("Account changed.") }
                if let reader = services.localWithBreakdowns {
                    return try reader(request, cancellation)
                }
                return LocalUsageUpdate(snapshot: try services.local(request, cancellation), homeBreakdowns: [])
            }
            DispatchQueue.main.async {
                self?.completeLocal(ticket, result: result)
            }
        }
    }

    private func completeLocal(_ ticket: RefreshTicket, result: Result<LocalUsageUpdate, Error>) {
        synchronizeAccount()
        let outcome: RefreshOutcome
        switch result {
        case .success(let value): outcome = RefreshOutcome.local(value.snapshot)
        case .failure(let error): outcome = RefreshOutcome(.failed, error: Self.normalizedErrorText(error))
        }
        let accepted = coordinator.complete(ticket, outcomes: [.localUsage: outcome], now: now())
        operations.removeValue(forKey: ticket.id)
        if accepted, outcome.phase != .failed, case .success(let value) = result {
            state.localUsage = value.snapshot
            state.homeUsageBreakdowns = value.homeBreakdowns
            state.accountWeeklyQuotaCosts = value.accountWeeklyQuotaCosts
        }
        notifyChange()
        refreshLocal(reason: .timer)
    }

    private func applyOfficial(_ update: OfficialUsageUpdate, monitor: QuotaMonitorSnapshot?) {
        guard update.error == nil else { return }
        let previousContext = state.accountContext
        let previousWindow = state.weeklyWindow.flatMap(QuotaWindowID.init)?.rawValue
        let previousSampleAt = state.quotaSampleAt
        let previousPrimaryHomes = state.primarySourceHomes
        if previousContext != update.accountContext {
            invalidateAlerts()
            state.quotaAlertError = nil
            if let ticket = coordinator.invalidate(.local, now: now(), clear: true) { operations[ticket.id]?.cancel() }
            state.localUsage = nil
            state.homeUsageBreakdowns = []
            state.accountWeeklyQuotaCosts = [:]
            state.resetCredits = nil
        }
        state.accountContext = update.accountContext
        state.primarySourceHomes = update.primarySourceHomes
        state.planType = update.planType
        state.quotaSampleAt = update.sampledAt
        state.weeklyWindow = update.weekly
        state.credits = update.outcomes[.credits]?.phase == .unavailable ? nil : update.credits
        if update.outcomes[.resetCredits]?.phase != .failed { state.resetCredits = update.resetCredits }
        let previousAdditional = Dictionary(uniqueKeysWithValues: state.additionalAccounts.map { ($0.codexHome, $0) })
        state.additionalAccounts = update.additionalAccounts.map { item in
            guard item.error != nil, item.weeklyWindow == nil, let retained = previousAdditional[item.codexHome] else {
                return item
            }
            return AccountQuotaSnapshot(
                codexHome: item.codexHome,
                sourceHomes: item.sourceHomes,
                isPrimary: false,
                accountContext: retained.accountContext ?? item.accountContext,
                planType: retained.planType ?? item.planType,
                weeklyWindow: retained.weeklyWindow,
                credits: retained.credits,
                resetCredits: retained.resetCredits,
                quotaFreshness: item.quotaFreshness,
                creditsFreshness: item.creditsFreshness,
                resetCreditsFreshness: item.resetCreditsFreshness,
                error: item.error,
                forecast: retained.forecast,
                weeklyQuotaCost: retained.weeklyQuotaCost
            )
        }
        state.quotaForecast = monitor?.forecast
        state.quotaMonitorError = monitor?.persistenceError
        let alerts = monitor?.alerts ?? []
        cancelAlerts(activeAlerts.filter { _, delivery in
            delivery.request.event.windowID != state.weeklyWindow.flatMap(QuotaWindowID.init)
                || (!delivery.accepted && !alerts.contains { $0.identifier == delivery.request.event.identifier })
        }.map(\.key))
        for alert in alerts { submitAlert(alert) }
        if previousContext != state.accountContext
            || previousWindow != state.weeklyWindow.flatMap(QuotaWindowID.init)?.rawValue
            || previousSampleAt != state.quotaSampleAt
            || previousPrimaryHomes != state.primarySourceHomes {
            refreshLocal(reason: .quotaChanged)
        }
    }

    private func submitAlert(_ event: QuotaAlertEvent) {
        guard alertsEnabled, !suspended, !stopped, let onQuotaAlert,
              services.identity() == coordinator.accountIdentity,
              event.accountScopeKey == state.accountContext?.scopeKey,
              event.windowID == state.weeklyWindow.flatMap(QuotaWindowID.init),
              (event.expiresAt ?? event.resetAt) > now(),
              !activeAlerts.values.contains(where: { $0.request.event.identifier == event.identifier }) else { return }
        let request = QuotaAlertRequest(event: event, identifier: event.identifier + "-" + UUID().uuidString)
        activeAlerts[request.identifier] = ActiveQuotaAlert(request: request,
            identity: coordinator.accountIdentity, deadline: now().addingTimeInterval(45))
        onQuotaAlert(request) { [weak self] error in
            self?.completeAlert(request, error: error)
        }
    }

    private func completeAlert(_ request: QuotaAlertRequest, error: String?) {
        synchronizeAccount()
        guard var delivery = activeAlerts[request.identifier], !delivery.accepted else {
            // A cancelled add() may finish later. Its unique attempt ID cannot
            // cancel a newer request for the same quota warning.
            if activeAlerts[request.identifier] == nil { onCancelQuotaAlerts?([request.identifier]) }
            return
        }
        guard alertsEnabled, !suspended, !stopped, delivery.deadline > now(),
              delivery.identity == coordinator.accountIdentity,
              request.event.accountScopeKey == state.accountContext?.scopeKey,
              request.event.windowID == state.weeklyWindow.flatMap(QuotaWindowID.init),
              (request.event.expiresAt ?? request.event.resetAt) > now() else {
            cancelAlerts([request.identifier])
            return
        }
        state.quotaAlertError = error
        if error != nil {
            cancelAlerts([request.identifier])
            notifyChange()
            return
        }
        delivery.accepted = true
        activeAlerts[request.identifier] = delivery
        let services = services
        let identity = delivery.identity
        executor.execute(.official) { [weak self] in
            guard services.identity() == identity else {
                DispatchQueue.main.async { self?.finishAlertAcknowledgement(request, error: nil) }
                return
            }
            let error = services.acknowledgeAlert(request.event)
            DispatchQueue.main.async { self?.finishAlertAcknowledgement(request, error: error) }
        }
        notifyChange()
    }

    private func finishAlertAcknowledgement(_ request: QuotaAlertRequest, error: String?) {
        synchronizeAccount()
        guard activeAlerts.removeValue(forKey: request.identifier) != nil else { return }
        state.quotaMonitorError = error
        notifyChange()
    }

    private func expireAlerts() {
        cancelAlerts(activeAlerts.filter { !$0.value.accepted && $0.value.deadline <= now() }.map(\.key))
    }

    private func invalidateAlerts() { cancelAlerts(Array(activeAlerts.keys)) }

    private func cancelAlerts(_ identifiers: [String]) {
        guard !identifiers.isEmpty else { return }
        // Accepted requests already belong to the notification center. Removing
        // them while their receipt is being saved could lose a confirmed alert.
        let pending = identifiers.filter { activeAlerts[$0]?.accepted != true }
        for identifier in identifiers { activeAlerts.removeValue(forKey: identifier) }
        if !pending.isEmpty { onCancelQuotaAlerts?(pending) }
    }

    public nonisolated static func normalizedErrorText(_ error: Error) -> String {
        error.localizedDescription.replacingOccurrences(of: "\t", with: " ")
            .split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }.joined(separator: "\n")
    }
}
