import AppKit
import CodexRateLimitsCore
import Foundation

import UserNotifications

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let tokenStatusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let notificationCenter = UNUserNotificationCenter.current()
    private var homeSelection = CodexHomePreferences.load()
    private lazy var refreshController = UsageRefreshController(selection: homeSelection)
    private var homesWindow: CodexHomesWindow?
    private var usageBreakdownWindow: UsageBreakdownWindow?
    private lazy var refreshEvents = RefreshEventMonitor(controller: refreshController)
    private let menu = NSMenu()
    private var accountCardItems: [NSMenuItem] = []
    private var accountCardViews: [RateLimitsMenuView] = []
    private let localUsagePanelItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let localUsagePanelView = LocalUsageMenuView(
        frame: NSRect(x: 0, y: 0, width: 440, height: LocalUsageMenuView.height(for: nil, freshness: nil))
    )
    private let errorItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let preferencesItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let preferencesView = PreferencesMenuView(frame: NSRect(x: 0, y: 0, width: 440, height: 104))
    private var currentAutoLaunchError: String?
    private var currentNotificationError: String?
    private var lastLoggedErrorDetails: String?
    private var isMenuOpen = false
    private var lastRateStatusKey: RateStatusImageKey?
    private var lastLocalStatusKey: StatusBarImageKey?

    private struct StatusBarImageKey: Equatable {
        let top: String
        let bottom: String?
        let centerBottom: Bool
        let fontSize: CGFloat
        let alpha: CGFloat
    }

    private struct MultiAccountColumn: Equatable {
        let tag: String
        let percentText: String
        let dimmed: Bool
        let isPrimary: Bool
    }

    private enum RateStatusImageKey: Equatable {
        case single(StatusBarImageKey)
        case multi(columns: [MultiAccountColumn], overflowCount: Int)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        ProcessInfo.processInfo.disableAutomaticTermination("Keep the Codex rate limits status item available")
        setupStatusItem()
        setupTokenStatusItem()
        setupMenu()
        refreshController.onChange = { [weak self] in self?.renderRefreshState() }
        refreshController.onQuotaAlert = { [weak self] request, completion in
            self?.deliverQuotaAlert(request, completion: completion)
        }
        refreshController.onCancelQuotaAlerts = { [weak self] in
            self?.notificationCenter.removePendingNotificationRequests(withIdentifiers: $0)
        }
        configureAutoLaunch()
        configureLocalUsageStatusItemVisibility()
        configureQuotaAlerts()
        refreshController.refresh()
        refreshEvents.start()
    }

    private func setupStatusItem() {
        guard let button = statusItem.button else { return }
        button.imagePosition = .imageOnly
        updateStatusImage("W --")
        button.toolTip = AppText.rateLimitStatusTooltip
        statusItem.menu = menu
    }

    private func setupTokenStatusItem() {
        guard let button = tokenStatusItem.button else { return }
        button.imagePosition = .imageOnly
        button.contentTintColor = nil
        button.image = makeStatusImage(top: AppText.consumption(nil), bottom: AppText.cacheHit(nil))
        button.toolTip = AppText.localUsageStatusTooltip
        tokenStatusItem.menu = menu
    }

    private func setupMenu() {
        menu.delegate = self
        localUsagePanelItem.isEnabled = false
        errorItem.isEnabled = false
        localUsagePanelItem.view = localUsagePanelView
        localUsagePanelView.onOpenDetails = { [weak self] in self?.showUsageBreakdown() }
        errorItem.isHidden = true
        preferencesItem.view = preferencesView
        preferencesView.configure(
            autoLaunchTarget: self,
            autoLaunchAction: #selector(toggleAutoLaunch),
            localUsageStatusItemTarget: self,
            localUsageStatusItemAction: #selector(toggleLocalUsageStatusItemVisibility),
            quotaAlertsTarget: self,
            quotaAlertsAction: #selector(toggleQuotaAlerts)
        )
        updateAutoLaunchMenu(enabled: AutoLaunchManager.preferredEnabled)
        preferencesView.updateLocalUsageStatusItem(visible: StatusItemPreferences.isLocalUsageStatusItemVisible)
        preferencesView.updateQuotaAlerts(enabled: QuotaAlertPreferences.isEnabled)

        syncAccountCardItems(count: 1)
        menu.addItem(.separator())
        menu.addItem(localUsagePanelItem)
        menu.addItem(.separator())
        menu.addItem(errorItem)
        menu.addItem(preferencesItem)
        menu.addItem(.separator())

        let detailsItem = NSMenuItem(title: AppText.openUsageDetailsMenu, action: #selector(showUsageBreakdown), keyEquivalent: "d")
        detailsItem.target = self
        menu.addItem(detailsItem)

        let homesItem = NSMenuItem(title: AppText.switchCodexHome, action: #selector(showCodexHomes), keyEquivalent: ",")
        homesItem.target = self
        menu.addItem(homesItem)

        let refreshItem = NSMenuItem(title: AppText.refreshNow, action: #selector(refreshFromMenu), keyEquivalent: "r")
        refreshItem.target = self
        menu.addItem(refreshItem)
        let rebuildItem = NSMenuItem(title: AppText.rebuildLocalUsage, action: #selector(rebuildLocalUsage), keyEquivalent: "")
        rebuildItem.target = self
        rebuildItem.toolTip = AppText.rebuildLocalUsageDetail
        menu.addItem(rebuildItem)

        let quitItem = NSMenuItem(title: AppText.quit, action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    private func syncAccountCardItems(count: Int) {
        let target = max(1, count)
        while accountCardItems.count < target {
            let empty = AccountCardConfiguration.empty()
            let view = RateLimitsMenuView(
                frame: NSRect(x: 0, y: 0, width: 440, height: RateLimitsMenuView.height(for: empty))
            )
            let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
            item.isEnabled = false
            item.view = view
            let insertIndex = accountCardItems.count
            menu.insertItem(item, at: insertIndex)
            accountCardItems.append(item)
            accountCardViews.append(view)
        }
        while accountCardItems.count > target {
            let item = accountCardItems.removeLast()
            accountCardViews.removeLast()
            menu.removeItem(item)
        }
    }

    @objc private func refreshFromMenu() { refreshController.refresh() }

    @objc private func showUsageBreakdown() {
        let report = refreshController.state.usageBreakdownReport(primaryFreshness: refreshController.freshness)
        if let usageBreakdownWindow {
            usageBreakdownWindow.update(report: report)
            usageBreakdownWindow.showWindow(nil)
            activateApp()
            return
        }
        usageBreakdownWindow = UsageBreakdownWindow(report: report) { [weak self] in
            self?.refreshController.refresh()
        }
        usageBreakdownWindow?.showWindow(nil)
        activateApp()
    }

    @objc private func showCodexHomes() {
        if let homesWindow, homesWindow.window?.isVisible == true {
            homesWindow.showWindow(nil)
            activateApp()
            return
        }
        homesWindow = CodexHomesWindow(selection: homeSelection) { [weak self] selection in
            guard let self else { return }
            try CodexHomePreferences.save(selection)
            guard selection != homeSelection else { return }
            homeSelection = selection
            refreshController.selectHomes(selection)
        }
        homesWindow?.showWindow(nil)
        activateApp()
    }

    private func activateApp() {
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    @objc private func rebuildLocalUsage() { refreshController.refreshLocal(reason: .rebuild) }

    func menuWillOpen(_ menu: NSMenu) {
        isMenuOpen = true
        refreshController.heartbeat()
        renderMenuCards(state: refreshController.state, freshness: refreshController.freshness)
    }

    func menuDidClose(_ menu: NSMenu) {
        isMenuOpen = false
    }

    func applicationWillTerminate(_ notification: Notification) {
        refreshEvents.stop()
        refreshController.stop()
    }

    @objc private func toggleAutoLaunch() {
        setAutoLaunch(enabled: preferencesView.isAutoLaunchChecked)
    }

    @objc private func toggleLocalUsageStatusItemVisibility() {
        setLocalUsageStatusItemVisible(preferencesView.isLocalUsageStatusItemChecked)
    }

    @objc private func toggleQuotaAlerts() {
        if preferencesView.isQuotaAlertsChecked {
            checkQuotaAlertAuthorization(requestIfNeeded: true)
        } else {
            setQuotaAlertsEnabled(false)
        }
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    private func configureAutoLaunch() {
        do {
            let enabled = try AutoLaunchManager.applyStoredPreference()
            updateAutoLaunchMenu(enabled: enabled)
        } catch {
            updateAutoLaunchMenu(enabled: AutoLaunchManager.preferredEnabled)
            showAutoLaunchError(error)
        }
    }

    private func setAutoLaunch(enabled: Bool) {
        do {
            try AutoLaunchManager.setEnabled(enabled)
            updateAutoLaunchMenu(enabled: enabled)
            currentAutoLaunchError = nil
            updateCombinedError()
        } catch {
            updateAutoLaunchMenu(enabled: AutoLaunchManager.preferredEnabled)
            showAutoLaunchError(error)
        }
    }

    private func updateAutoLaunchMenu(enabled: Bool) {
        preferencesView.updateAutoLaunch(enabled: enabled)
    }

    private func configureLocalUsageStatusItemVisibility() {
        updateLocalUsageStatusItemVisibility(visible: StatusItemPreferences.isLocalUsageStatusItemVisible)
    }

    private func setLocalUsageStatusItemVisible(_ visible: Bool) {
        StatusItemPreferences.setLocalUsageStatusItemVisible(visible)
        updateLocalUsageStatusItemVisibility(visible: visible)
    }

    private func updateLocalUsageStatusItemVisibility(visible: Bool) {
        preferencesView.updateLocalUsageStatusItem(visible: visible)
        tokenStatusItem.isVisible = visible
    }

    private func configureQuotaAlerts() {
        notificationCenter.delegate = self
        let enabled = QuotaAlertPreferences.isEnabled
        preferencesView.updateQuotaAlerts(enabled: enabled)
        guard enabled else { return }
        checkQuotaAlertAuthorization(requestIfNeeded: true)
    }

    private func checkQuotaAlertAuthorization(requestIfNeeded: Bool) {
        notificationCenter.getNotificationSettings { [weak self] settings in
            let authorizationStatus = settings.authorizationStatus.rawValue
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch UNAuthorizationStatus(rawValue: authorizationStatus) {
                case .authorized, .provisional, .ephemeral:
                    self.setQuotaAlertsEnabled(true)
                case .notDetermined where requestIfNeeded:
                    self.requestQuotaAlertAuthorization()
                case .denied:
                    self.setQuotaAlertsEnabled(false, error: AppText.notificationPermissionDenied)
                case .notDetermined:
                    self.setQuotaAlertsEnabled(false)
                case .some(_), nil:
                    self.setQuotaAlertsEnabled(false, error: AppText.notificationPermissionDenied)
                }
            }
        }
    }

    private func requestQuotaAlertAuthorization() {
        notificationCenter.requestAuthorization(options: [.alert, .sound]) { [weak self] granted, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let error {
                    self.setQuotaAlertsEnabled(false, error: UsageRefreshController.normalizedErrorText(error))
                } else if granted {
                    self.setQuotaAlertsEnabled(true)
                } else {
                    self.setQuotaAlertsEnabled(false, error: AppText.notificationPermissionDenied)
                }
            }
        }
    }

    private func setQuotaAlertsEnabled(_ enabled: Bool, error: String? = nil) {
        QuotaAlertPreferences.setEnabled(enabled)
        refreshController.alertsEnabled = enabled
        currentNotificationError = error
        preferencesView.updateQuotaAlerts(enabled: enabled)
        updateCombinedError()
        if enabled {
            refreshController.refreshOfficial()
        }
    }

    private func showAutoLaunchError(_ error: Error) {
        currentAutoLaunchError = Self.errorToolTip(error)
        updateCombinedError()
    }

    private func deliverQuotaAlert(_ delivery: QuotaAlertRequest,
                                   completion: @escaping @MainActor @Sendable (String?) -> Void) {
        let event = delivery.event
        let content = UNMutableNotificationContent()
        content.title = AppText.quotaAlertTitle(event)
        content.body = AppText.quotaAlertBody(event)
        content.sound = .default
        content.threadIdentifier = "quota-alerts"
        let request = UNNotificationRequest(identifier: delivery.identifier, content: content, trigger: nil)
        notificationCenter.add(request) { error in
            Task { @MainActor in
                completion(error.map(UsageRefreshController.normalizedErrorText))
            }
        }
    }

    private func renderRefreshState() {
        let state = refreshController.state
        let freshness = refreshController.freshness
        let accounts = state.allAccounts(primaryFreshness: freshness)
        let quotaOld = freshness.quota.isStale || freshness.quota.error != nil
        let localOld = freshness.localUsage.isStale || freshness.localUsage.error != nil

        if accounts.count <= 1 {
            let rateTop = state.weeklyRemaining.map { "W \($0)%" } ?? "W --"
            let rateReset = state.weeklyWindow?.resetDate.map(AppText.statusBarResetDate)
            let rateAlpha: CGFloat = quotaOld ? 0.55 : 1
            let rateKey = RateStatusImageKey.single(
                StatusBarImageKey(top: rateTop, bottom: rateReset, centerBottom: rateReset != nil, fontSize: 10, alpha: rateAlpha)
            )
            if rateKey != lastRateStatusKey {
                lastRateStatusKey = rateKey
                updateStatusImage(rateTop, reset: rateReset)
                statusItem.button?.alphaValue = rateAlpha
            }
        } else {
            let tags = AccountTagFormatter.statusBarTags(for: accounts)
            let maxVisible = 3
            let visibleAccounts = accounts.prefix(maxVisible)
            let columns: [MultiAccountColumn] = visibleAccounts.enumerated().map { index, account in
                let dimmed = account.quotaFreshness?.isStale == true || account.quotaFreshness?.error != nil
                return MultiAccountColumn(
                    tag: tags[index],
                    percentText: account.weeklyRemaining.map { "\($0)%" } ?? "--",
                    dimmed: dimmed,
                    isPrimary: account.isPrimary
                )
            }
            let overflow = max(0, accounts.count - maxVisible)
            let rateKey = RateStatusImageKey.multi(columns: columns, overflowCount: overflow)
            if rateKey != lastRateStatusKey {
                lastRateStatusKey = rateKey
                statusItem.button?.contentTintColor = nil
                statusItem.button?.image = makeMultiAccountStatusImage(columns: columns, overflowCount: overflow)
                statusItem.button?.alphaValue = 1
            }
        }

        let consumption = state.localUsage?.display?.consumptionLabel ?? AppText.consumption(nil)
        let cacheHit = state.localUsage?.display?.cacheHitLabel ?? AppText.cacheHit(MenuDrawing.formatPercent(state.localUsage?.cacheHitPercent))
        let localAlpha: CGFloat = localOld ? 0.55 : 1
        let localKey = StatusBarImageKey(top: consumption, bottom: cacheHit, centerBottom: false, fontSize: 11, alpha: localAlpha)
        if localKey != lastLocalStatusKey {
            lastLocalStatusKey = localKey
            tokenStatusItem.button?.image = makeStatusImage(top: consumption, bottom: cacheHit)
            tokenStatusItem.button?.alphaValue = localAlpha
        }

        let forecast = quotaOld ? nil : state.quotaForecast
        let cost = state.matchingWeeklyQuotaCost
        var rateTooltipParts = [
            AppText.rateLimitTooltip(
                weekly: state.weeklyRemaining.map { "\($0)%" } ?? "--",
                resetCount: state.resetAvailableCount,
                forecast: forecast,
                weeklyQuotaCost: cost
            ),
            AppText.officialCreditsBalance(state.credits),
        ]
        if accounts.count > 1 {
            let extraSummaries = accounts.dropFirst().map { account -> String in
                let title = AccountTagFormatter.displayTitle(for: account)
                let pct = account.weeklyRemaining.map { "\($0)%" } ?? "--"
                let reset = account.weeklyWindow?.resetDate.map { AppText.resetDisplay($0, includeDate: true) }
                let balance = AppText.officialCreditsBalance(account.credits)
                let resets = account.resetCredits?.display?.summaryLabel ?? AppText.availableCount(account.resetAvailableCount)
                let extraForecast = account.forecast.map(AppText.quotaForecastLabel)
                let extraCost = account.weeklyQuotaCost.flatMap { $0.estimatedQuotaUSD != nil ? AppText.weeklyQuotaEstimatedCost($0) : nil }
                return [title, pct, reset, balance, resets, extraForecast, extraCost].compactMap { $0 }.joined(separator: " · ")
            }
            rateTooltipParts += extraSummaries
        }
        rateTooltipParts.append(AppText.refreshDetails(freshness))
        let rateTooltip = rateTooltipParts.joined(separator: "\n")
        if statusItem.button?.toolTip != rateTooltip {
            statusItem.button?.toolTip = rateTooltip
        }

        let localTooltip = [state.localUsage?.display?.estimatedCostLabel,
            state.localUsage?.display?.estimatedCreditsLabel, state.localUsage?.display?.pricingCoverageLabel,
            AppText.unpricedUsageDetails(state.localUsage?.unpricedUsage), AppText.pricingDetails(state.localUsage?.pricing),
            AppText.autoReviewDetails(state.localUsage?.autoReviewUsage),
            state.localUsage.map(AppText.scanDetails), AppText.refreshDetails(freshness)].compactMap { $0 }.joined(separator: "\n")
        if tokenStatusItem.button?.toolTip != localTooltip {
            tokenStatusItem.button?.toolTip = localTooltip
        }

        let groups = state.accountGroups(primaryFreshness: freshness)
        if isMenuOpen {
            renderMenuCards(state: state, freshness: freshness)
        } else {
            syncAccountCardItems(count: groups.count)
        }
        if let usageBreakdownWindow, usageBreakdownWindow.window?.isVisible == true {
            usageBreakdownWindow.update(report: state.usageBreakdownReport(primaryFreshness: freshness))
        }
        updateCombinedError()
    }

    private func renderMenuCards(state: UsageRefreshState, freshness: RefreshSnapshot) {
        let accounts = state.allAccounts(primaryFreshness: freshness)
        let groups = state.accountGroups(primaryFreshness: freshness)
        let quotaOld = freshness.quota.isStale || freshness.quota.error != nil
        let localStale = freshness.localUsage.isStale
        let forecast = quotaOld ? nil : state.quotaForecast
        let cost = state.matchingWeeklyQuotaCost
        let showPrimaryBadge = accounts.count > 1

        syncAccountCardItems(count: groups.count)
        for (index, group) in groups.enumerated() {
            let configuration = AccountCardConfiguration(
                group: group,
                showPrimaryBadge: showPrimaryBadge,
                forecast: group.isPrimaryGroup ? forecast : nil,
                weeklyQuotaCost: group.isPrimaryGroup ? cost : nil,
                localUsageStale: localStale,
                fullRefreshSnapshot: group.isPrimaryGroup ? freshness : nil
            )
            accountCardViews[index].update(configuration)
        }
        localUsagePanelView.update(state.localUsage, freshness: freshness.localUsage)
    }

    private func updateCombinedError() {
        let state = refreshController.state
        let freshness = refreshController.freshness
        var details = RefreshSource.allCases.compactMap { source in
            freshness[source].error.map { "\(AppText.refreshSourceName(source)): \($0)" }
        }
        for account in state.additionalAccounts {
            if let error = account.error, !error.isEmpty {
                details.append("\(AccountTagFormatter.displayTitle(for: account)): \(error)")
            }
        }
        if let error = currentAutoLaunchError { details.append("\(AppText.autoLaunchFailure): \(error)") }
        if let persistence = state.localUsage?.persistence, persistence.status == .pending {
            details.append([AppText.cachePersistence(persistence), persistence.error].compactMap { $0 }.joined(separator: ": "))
        }
        if let quotaMonitorError = state.quotaMonitorError, !quotaMonitorError.isEmpty {
            details.append("\(AppText.quotaForecastErrorLabel): \(quotaMonitorError)")
        }
        if let notificationError = currentNotificationError ?? state.quotaAlertError, !notificationError.isEmpty {
            details.append("\(AppText.quotaAlertsErrorLabel): \(notificationError)")
        }

        guard !details.isEmpty else {
            errorItem.title = ""
            errorItem.toolTip = nil
            errorItem.isHidden = true
            lastLoggedErrorDetails = nil
            return
        }

        let detailText = details.joined(separator: "\n")
        errorItem.title = AppText.partialRefreshFailure
        errorItem.toolTip = detailText
        errorItem.isHidden = false
        if detailText != lastLoggedErrorDetails {
            lastLoggedErrorDetails = detailText
            AppLog.appendAsync("partial refresh failure: \(details.joined(separator: " | "))")
        }
    }

    private static func errorToolTip(_ error: Error) -> String {
        let detail = UsageRefreshController.normalizedErrorText(error)
        guard detail.count > 1200 else { return detail }
        let endIndex = detail.index(detail.startIndex, offsetBy: 1200)
        return "\(detail[..<endIndex])..."
    }

    private func updateStatusImage(_ text: String, reset: String? = nil) {
        guard let button = statusItem.button else { return }
        // A nil tint lets AppKit choose a contrasting foreground for the current menu bar appearance.
        button.contentTintColor = nil
        button.image = makeStatusImage(top: text, bottom: reset, centerBottom: reset != nil, fontSize: 10)
    }

    private func splitStatusLine(_ text: String) -> (title: String, value: String) {
        let parts = text.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
        if parts.count == 2 {
            return (String(parts[0]), String(parts[1]))
        }
        return ("", text)
    }

    private func makeStatusImage(
        top: String,
        bottom: String? = nil,
        centerBottom: Bool = false,
        fontSize: CGFloat = 11
    ) -> NSImage {
        let titleParagraph = NSMutableParagraphStyle()
        titleParagraph.alignment = .right
        let valueParagraph = NSMutableParagraphStyle()
        valueParagraph.alignment = .left
        let centeredParagraph = NSMutableParagraphStyle()
        centeredParagraph.alignment = .center
        let font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .bold)
        let titleAttributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.black,
            .paragraphStyle: titleParagraph,
        ]
        let valueAttributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.black,
            .paragraphStyle: valueParagraph,
        ]
        let centeredAttributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.black,
            .paragraphStyle: centeredParagraph,
        ]
        let rawLines = [top, bottom].compactMap { $0 }
        let lines = rawLines.map { splitStatusLine($0) }
        let columnLines = centerBottom && lines.count > 1 ? [lines[0]] : lines
        let titleWidth = ceil(columnLines.map {
            NSString(string: $0.title).size(withAttributes: titleAttributes).width
        }.max() ?? 0)
        let valueWidth = ceil(columnLines.map {
            NSString(string: $0.value).size(withAttributes: valueAttributes).width
        }.max() ?? 0)
        let gap: CGFloat = 7
        let horizontalPadding: CGFloat = 4
        let columnContentWidth = titleWidth + gap + valueWidth
        let centeredBottomWidth = centerBottom && rawLines.count > 1
            ? ceil(NSString(string: rawLines[1]).size(withAttributes: centeredAttributes).width)
            : 0
        let contentWidth = max(columnContentWidth, centeredBottomWidth)
        let size = NSSize(width: max(58, contentWidth + horizontalPadding * 2), height: 28)
        let originX = floor((size.width - columnContentWidth) / 2)
        let titleRect = NSRect(x: originX, y: 0, width: titleWidth, height: 12)
        let valueRect = NSRect(x: originX + titleWidth + gap, y: 0, width: valueWidth, height: 12)

        let image = NSImage(size: size, flipped: false) { _ in
            for (index, line) in lines.enumerated() {
                let y: CGFloat = lines.count == 1 ? 8.5 : (index == 0 ? 14.5 : 2.5)
                if centerBottom && index == 1 {
                    let centeredRect = NSRect(x: 0, y: y, width: size.width, height: 12)
                    NSString(string: rawLines[index]).draw(in: centeredRect, withAttributes: centeredAttributes)
                } else {
                    NSString(string: line.title).draw(in: titleRect.offsetBy(dx: 0, dy: y), withAttributes: titleAttributes)
                    NSString(string: line.value).draw(in: valueRect.offsetBy(dx: 0, dy: y), withAttributes: valueAttributes)
                }
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    private func makeMultiAccountStatusImage(columns: [MultiAccountColumn], overflowCount: Int) -> NSImage {
        let centered = NSMutableParagraphStyle()
        centered.alignment = .center
        centered.lineBreakMode = .byClipping

        let tagFont = NSFont.systemFont(ofSize: 9, weight: .semibold)
        let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .bold)
        let overflowFont = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .semibold)

        let columnWidths: [CGFloat] = columns.map { column in
            let tagW = ceil(NSString(string: column.tag).size(withAttributes: [.font: tagFont]).width)
            let valW = ceil(NSString(string: column.percentText).size(withAttributes: [.font: valueFont]).width)
            return max(30, max(tagW, valW) + 6)
        }
        let overflowText = overflowCount > 0 ? "+\(overflowCount)" : nil
        let overflowWidth: CGFloat = overflowText.map {
            max(18, ceil(NSString(string: $0).size(withAttributes: [.font: overflowFont]).width) + 6)
        } ?? 0

        let dividerSpacing: CGFloat = 5
        let horizontalPadding: CGFloat = 4
        let totalSegments = columns.count + (overflowText != nil ? 1 : 0)
        let totalWidth = horizontalPadding * 2
            + columnWidths.reduce(0, +)
            + overflowWidth
            + CGFloat(max(0, totalSegments - 1)) * dividerSpacing

        let size = NSSize(width: totalWidth, height: 28)
        let image = NSImage(size: size, flipped: false) { _ in
            var x = horizontalPadding
            for (index, column) in columns.enumerated() {
                let width = columnWidths[index]
                let alpha: CGFloat = column.dimmed ? 0.45 : 1.0
                let tagColor = NSColor.black.withAlphaComponent(column.isPrimary ? alpha * 0.92 : alpha * 0.68)
                let valueColor = NSColor.black.withAlphaComponent(alpha)

                NSString(string: column.tag).draw(
                    in: NSRect(x: x, y: 14.5, width: width, height: 11),
                    withAttributes: [.font: tagFont, .foregroundColor: tagColor, .paragraphStyle: centered]
                )
                NSString(string: column.percentText).draw(
                    in: NSRect(x: x, y: 3.0, width: width, height: 12),
                    withAttributes: [.font: valueFont, .foregroundColor: valueColor, .paragraphStyle: centered]
                )
                if column.isPrimary {
                    let barWidth = min(14, width - 10)
                    let indicator = NSBezierPath(
                        roundedRect: NSRect(x: x + (width - barWidth) / 2, y: 0.75, width: barWidth, height: 1.5),
                        xRadius: 0.75,
                        yRadius: 0.75
                    )
                    valueColor.setFill()
                    indicator.fill()
                }
                x += width
                let hasNext = index < columns.count - 1 || overflowText != nil
                if hasNext {
                    let dividerX = x + dividerSpacing / 2
                    let divider = NSBezierPath()
                    divider.move(to: NSPoint(x: dividerX, y: 5))
                    divider.line(to: NSPoint(x: dividerX, y: 23))
                    divider.lineWidth = 0.75
                    NSColor.black.withAlphaComponent(0.30).setStroke()
                    divider.stroke()
                    x += dividerSpacing
                }
            }
            if let overflowText {
                NSString(string: overflowText).draw(
                    in: NSRect(x: x, y: 8.5, width: overflowWidth, height: 12),
                    withAttributes: [.font: overflowFont, .foregroundColor: NSColor.black.withAlphaComponent(0.75), .paragraphStyle: centered]
                )
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

}
