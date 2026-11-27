import AppKit
import CodexRateLimitsCore
import Foundation

struct AccountCardConfiguration {
    let group: AccountQuotaGroup
    let showPrimaryBadge: Bool
    let forecast: QuotaForecast?
    let weeklyQuotaCost: WeeklyQuotaCostEstimate?
    let localUsageStale: Bool
    let fullRefreshSnapshot: RefreshSnapshot?

    init(
        group: AccountQuotaGroup,
        showPrimaryBadge: Bool,
        forecast: QuotaForecast?,
        weeklyQuotaCost: WeeklyQuotaCostEstimate?,
        localUsageStale: Bool,
        fullRefreshSnapshot: RefreshSnapshot?
    ) {
        self.group = group
        self.showPrimaryBadge = showPrimaryBadge
        self.forecast = forecast
        self.weeklyQuotaCost = weeklyQuotaCost
        self.localUsageStale = localUsageStale
        self.fullRefreshSnapshot = fullRefreshSnapshot
    }

    init(
        account: AccountQuotaSnapshot,
        showPrimaryBadge: Bool,
        forecast: QuotaForecast?,
        weeklyQuotaCost: WeeklyQuotaCostEstimate?,
        localUsageStale: Bool,
        fullRefreshSnapshot: RefreshSnapshot?
    ) {
        let title = AccountTagFormatter.displayTitle(for: account)
        let id = account.accountContext?.accountLabel.map { "email:\($0.lowercased())" } ?? "home:\(account.codexHome)"
        self.init(
            group: AccountQuotaGroup(id: id, title: title, accounts: [account]),
            showPrimaryBadge: showPrimaryBadge,
            forecast: forecast,
            weeklyQuotaCost: weeklyQuotaCost,
            localUsageStale: localUsageStale,
            fullRefreshSnapshot: fullRefreshSnapshot
        )
    }

    static func empty() -> Self {
        let placeholder = AccountQuotaSnapshot(
            codexHome: "",
            sourceHomes: [],
            isPrimary: true,
            accountContext: nil,
            weeklyWindow: nil,
            credits: nil,
            resetCredits: nil,
            quotaFreshness: nil,
            creditsFreshness: nil,
            resetCreditsFreshness: nil,
            error: nil
        )
        return Self(
            account: placeholder,
            showPrimaryBadge: false,
            forecast: nil,
            weeklyQuotaCost: nil,
            localUsageStale: false,
            fullRefreshSnapshot: nil
        )
    }
}

final class RateLimitsMenuView: NSView {
    private let cardView = RateLimitsCardView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        cardView.frame = NSRect(x: 16, y: 4, width: bounds.width - 32, height: bounds.height - 8)
        addSubview(cardView)
    }

    func update(_ configuration: AccountCardConfiguration) {
        let h = Self.height(for: configuration)
        setFrameSize(NSSize(width: frame.width, height: h))
        cardView.frame = NSRect(x: 16, y: 4, width: bounds.width - 32, height: h - 8)
        cardView.update(configuration)
    }

    static func height(for configuration: AccountCardConfiguration) -> CGFloat {
        RateLimitsDrawingView.cardHeight(for: configuration) + 8
    }
}

class RateLimitsDrawingView: NSView {
    private var configuration = AccountCardConfiguration.empty()

    override var isFlipped: Bool {
        true
    }

    static func cardHeight(for config: AccountCardConfiguration) -> CGFloat {
        let accounts = config.group.accounts
        guard !accounts.isEmpty else { return 120 }
        if accounts.count == 1 {
            return singleAccountCardHeight(account: accounts[0], config: config)
        }
        var nextY: CGFloat = 34 // Shared email header
        for (index, account) in accounts.enumerated() {
            nextY += 8 // Section divider + top gap
            nextY += groupedWorkspaceSectionHeight(account: account, config: config)
            if index < accounts.count - 1 {
                nextY += 6
            }
        }
        return nextY + 8
    }

    private static func singleAccountCardHeight(account: AccountQuotaSnapshot, config: AccountCardConfiguration) -> CGFloat {
        var nextY: CGFloat = 111
        nextY += 8 + 19 // Divider + reset credits row
        let detailRows = visibleResetDetailRows(for: account.resetCredits)
        if !detailRows.isEmpty {
            nextY += CGFloat(detailRows.count * 16) + 2
        }
        if AppText.compactRateLimitFreshness(
            quota: account.quotaFreshness,
            credits: account.creditsFreshness,
            resetCredits: account.resetCreditsFreshness
        ) != nil {
            nextY += 18
        }
        return nextY + 8
    }

    private static func groupedWorkspaceSectionHeight(account: AccountQuotaSnapshot, config: AccountCardConfiguration) -> CGFloat {
        var height: CGFloat = 25 // Workspace sub-header + credits badge
        height += 34 // Weekly quota row + progress bar
        height += 41 // Forecast + weekly quota cost
        height += 19 // Compact reset credits row
        let detailRows = visibleResetDetailRows(for: account.resetCredits)
        if !detailRows.isEmpty {
            height += CGFloat(detailRows.count * 16) + 2
        }
        if AppText.compactRateLimitFreshness(
            quota: account.quotaFreshness,
            credits: account.creditsFreshness,
            resetCredits: account.resetCreditsFreshness
        ) != nil {
            height += 18
        }
        return height
    }

    private static func resolvedForecast(for account: AccountQuotaSnapshot, config: AccountCardConfiguration) -> QuotaForecast? {
        if let own = account.forecast { return own }
        if account.isPrimary, let fallback = config.forecast { return fallback }
        guard account.error == nil, let window = account.weeklyWindow else { return nil }
        return QuotaForecastEngine.forecast(window: window, samples: [])
    }

    private static func resolvedWeeklyQuotaCost(for account: AccountQuotaSnapshot, config: AccountCardConfiguration) -> WeeklyQuotaCostEstimate? {
        account.weeklyQuotaCost ?? (account.isPrimary ? config.weeklyQuotaCost : nil)
    }

    private static func isWeeklyValueStale(for account: AccountQuotaSnapshot, config: AccountCardConfiguration) -> Bool {
        account.quotaFreshness?.isStale == true || config.localUsageStale
    }

    private static func visibleResetDetailRows(for resetCredits: ResetCreditsSnapshot?) -> [String] {
        guard resetCredits?.detailsAvailable == true else { return [] }
        return Array((resetCredits?.display?.detailLabels ?? []).prefix(4))
    }

    func update(_ configuration: AccountCardConfiguration) {
        self.configuration = configuration
        toolTip = Self.buildTooltip(for: configuration)
        needsDisplay = true
    }

    private static func buildTooltip(for config: AccountCardConfiguration) -> String {
        let sections = config.group.accounts.map { account -> String in
            var parts: [String] = []
            if config.group.accounts.count > 1 {
                parts.append(AccountTagFormatter.workspaceTitle(for: account))
            }
            if let context = account.accountContext {
                parts.append(AppText.accountSourceDetail(context))
            } else if !account.codexHome.isEmpty {
                parts.append(AccountTagFormatter.displayPath(account.codexHome))
            }
            if account.sourceHomes.count > 1 {
                parts.append(AppText.mergedFoldersTooltip(account.sourceHomes.map { AccountTagFormatter.displayPath($0) }))
            }
            if account.isPrimary, let full = config.fullRefreshSnapshot {
                parts.append(AppText.refreshDetails(full))
            } else {
                parts.append(AppText.freshnessDetails(account.quotaFreshness, source: .quota))
                parts.append(AppText.freshnessDetails(account.creditsFreshness, source: .credits))
                parts.append(AppText.freshnessDetails(account.resetCreditsFreshness, source: .resetCredits))
            }
            parts.append(AppText.officialCreditsBalance(account.credits))
            if let reset = account.resetCredits {
                let summary = reset.display?.summaryLabel ?? AppText.availableCount(reset.availableCount)
                var resetLines = ["\(AppText.resetCreditsTitle) · \(summary)"]
                let visibleCredits = reset.credits.contains { $0.status == "available" }
                    ? reset.credits.filter { $0.status == "available" }
                    : reset.credits
                if let details = reset.display?.detailLabels, !details.isEmpty {
                    for (index, label) in details.prefix(4).enumerated() {
                        let meta = visibleCredits.indices.contains(index)
                            ? [visibleCredits[index].title, visibleCredits[index].description].compactMap { $0 }.joined(separator: " — ")
                            : ""
                        resetLines.append(meta.isEmpty ? label : "\(label) · \(meta)")
                    }
                } else if reset.availableCount == 0 {
                    resetLines.append(AppText.noResetCredits)
                } else if reset.availableCount == nil {
                    resetLines.append(AppText.resetCreditsUnavailable)
                }
                parts.append(resetLines.joined(separator: "\n"))
            }
            let weeklyCost = resolvedWeeklyQuotaCost(for: account, config: config)
            if account.isPrimary || weeklyCost != nil {
                parts.append(AppText.costEstimateDisclaimer)
                let valuationDetails = AppText.weeklyValuationDetails(weeklyCost?.valuation)
                if !valuationDetails.isEmpty { parts.append(valuationDetails) }
                if let unpriced = AppText.unpricedUsageDetails(weeklyCost?.unpricedUsage) { parts.append(unpriced) }
                if let autoReview = AppText.autoReviewDetails(weeklyCost?.autoReviewUsage) { parts.append(autoReview) }
                if let models = weeklyCost?.unpricedModels, !models.isEmpty { parts.append(models.joined(separator: ", ")) }
            }
            if !account.isPrimary, let error = account.error, !error.isEmpty {
                parts.append(error)
            }
            return parts.filter { !$0.isEmpty }.joined(separator: "\n")
        }
        return sections.joined(separator: "\n\n")
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        let accounts = configuration.group.accounts
        guard !accounts.isEmpty else { return }
        if accounts.count == 1 {
            drawSingleAccountCard(accounts[0])
        } else {
            drawGroupedAccountCard(accounts)
        }
    }

    private func drawSingleAccountCard(_ account: AccountQuotaSnapshot) {
        let labelColor = NSColor.labelColor
        let secondaryColor = NSColor.secondaryLabelColor

        let badgeRect = drawCreditsBadge(account: account, y: 9)
        drawHeaderTitle(
            title: AccountTagFormatter.displayTitle(for: account),
            hasIdentity: account.accountContext != nil || !account.codexHome.isEmpty,
            isPrimary: account.isPrimary,
            showPrimaryBadge: configuration.showPrimaryBadge,
            rightLimit: badgeRect.minX - 8
        )

        drawQuotaRow(label: AppText.weeklyLimit, account: account, y: 36)

        drawAccountAnalytics(account: account, startY: 72)
        var nextY: CGFloat = 111

        drawHairlineDivider(atY: nextY + 1)
        nextY += 8

        nextY = drawResetAndFreshness(account: account, startY: nextY, labelColor: labelColor, secondaryColor: secondaryColor)
        _ = nextY
    }

    private func drawGroupedAccountCard(_ accounts: [AccountQuotaSnapshot]) {
        let labelColor = NSColor.labelColor
        let secondaryColor = NSColor.secondaryLabelColor

        // Shared email header at top of the grouped card.
        let iconColor: NSColor = configuration.group.isPrimaryGroup ? .controlAccentColor : .secondaryLabelColor
        drawSymbol("person.crop.circle.fill", in: NSRect(x: 12, y: 12, width: 14, height: 14), color: iconColor)
        drawText(
            configuration.group.title,
            in: NSRect(x: 32, y: 10, width: bounds.width - 44, height: 18),
            font: .systemFont(ofSize: 12, weight: .bold),
            color: labelColor
        )

        var nextY: CGFloat = 34
        for (index, account) in accounts.enumerated() {
            drawHairlineDivider(atY: nextY)
            nextY += 8

            let badgeRect = drawCreditsBadge(account: account, y: nextY)
            drawWorkspaceSubHeader(account: account, y: nextY, rightLimit: badgeRect.minX - 8)
            nextY += 25

            drawQuotaRow(label: AppText.weeklyLimit, account: account, y: nextY)
            nextY += 34

            drawAccountAnalytics(account: account, startY: nextY + 2)
            nextY += 41

            nextY = drawResetAndFreshness(account: account, startY: nextY, labelColor: labelColor, secondaryColor: secondaryColor)
            if index < accounts.count - 1 {
                nextY += 6
            }
        }
    }

    private func drawAccountAnalytics(account: AccountQuotaSnapshot, startY: CGFloat) {
        let quotaStaleOrError = account.quotaFreshness?.isStale == true || account.quotaFreshness?.error != nil
        let forecast = quotaStaleOrError ? nil : Self.resolvedForecast(for: account, config: configuration)
        drawForecast(forecast, y: startY)

        let estimate = Self.resolvedWeeklyQuotaCost(for: account, config: configuration)
        let stale = Self.isWeeklyValueStale(for: account, config: configuration)
        if estimate?.estimatedQuotaUSD != nil {
            drawWeeklyQuotaCost(estimate, y: startY + 21, dimmed: stale)
        } else if stale {
            drawSymbol("dollarsign.circle.fill", in: NSRect(x: 12, y: startY + 21, width: 14, height: 14), color: .tertiaryLabelColor)
            drawText(AppText.staleWeeklyValue, in: NSRect(x: 32, y: startY + 20, width: bounds.width - 44, height: 16), font: .systemFont(ofSize: 10.5), color: .secondaryLabelColor)
        } else {
            drawWeeklyQuotaCost(estimate, y: startY + 21, dimmed: false)
        }
    }

    private func drawResetAndFreshness(
        account: AccountQuotaSnapshot,
        startY: CGFloat,
        labelColor: NSColor,
        secondaryColor: NSColor
    ) -> CGFloat {
        var nextY = startY
        drawResetCreditsSection(account.resetCredits, freshness: account.resetCreditsFreshness, y: nextY)
        nextY += 19
        let detailRows = Self.visibleResetDetailRows(for: account.resetCredits)
        if !detailRows.isEmpty {
            for (index, row) in detailRows.enumerated() {
                drawText(row, in: NSRect(x: 32, y: nextY + CGFloat(index * 16), width: bounds.width - 44, height: 15),
                         font: .monospacedDigitSystemFont(ofSize: 10, weight: .regular), color: labelColor)
            }
            nextY += CGFloat(detailRows.count * 16) + 2
        }
        if let compactFreshness = AppText.compactRateLimitFreshness(
            quota: account.quotaFreshness,
            credits: account.creditsFreshness,
            resetCredits: account.resetCreditsFreshness
        ) {
            drawText(compactFreshness, in: NSRect(x: 12, y: nextY + 1, width: bounds.width - 24, height: 15), font: .systemFont(ofSize: 10), color: secondaryColor)
            nextY += 18
        }
        return nextY
    }

    private func drawHairlineDivider(atY y: CGFloat) {
        let divider = NSBezierPath()
        divider.move(to: NSPoint(x: 12, y: y))
        divider.line(to: NSPoint(x: bounds.width - 12, y: y))
        divider.lineWidth = 0.5
        NSColor.separatorColor.withAlphaComponent(0.35).setStroke()
        divider.stroke()
    }

    private func drawHeaderTitle(
        title: String,
        hasIdentity: Bool,
        isPrimary: Bool,
        showPrimaryBadge: Bool,
        rightLimit: CGFloat
    ) {
        let iconName = hasIdentity ? "person.crop.circle.fill" : "chart.bar.fill"
        let iconColor: NSColor = (showPrimaryBadge && isPrimary) ? .controlAccentColor : .secondaryLabelColor
        drawSymbol(iconName, in: NSRect(x: 12, y: 12, width: 14, height: 14), color: iconColor)

        let titleFont = NSFont.systemFont(ofSize: 12, weight: .bold)
        let availableWidth = max(40, rightLimit - 32)
        drawTitleWithOptionalPrimaryPill(
            title: title,
            font: titleFont,
            x: 32,
            y: 10,
            height: 18,
            pillY: 11,
            availableWidth: availableWidth,
            showPrimaryPill: showPrimaryBadge && isPrimary
        )
    }

    private func drawWorkspaceSubHeader(account: AccountQuotaSnapshot, y: CGFloat, rightLimit: CGFloat) {
        let title = AccountTagFormatter.workspaceTitle(for: account)
        let font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        let availableWidth = max(40, rightLimit - 12)
        drawTitleWithOptionalPrimaryPill(
            title: title,
            font: font,
            x: 12,
            y: y + 2,
            height: 16,
            pillY: y + 2,
            availableWidth: availableWidth,
            showPrimaryPill: configuration.showPrimaryBadge && account.isPrimary
        )
    }

    private func drawTitleWithOptionalPrimaryPill(
        title: String,
        font: NSFont,
        x: CGFloat,
        y: CGFloat,
        height: CGFloat,
        pillY: CGFloat,
        availableWidth: CGFloat,
        showPrimaryPill: Bool
    ) {
        if showPrimaryPill {
            let tag = AppText.primaryAccountBadge
            let tagFont = NSFont.systemFont(ofSize: 9.5, weight: .semibold)
            let tagTextWidth = ceil(NSString(string: tag).size(withAttributes: [.font: tagFont]).width)
            let tagWidth = tagTextWidth + 10
            let gap: CGFloat = 6
            let measuredTitle = ceil(NSString(string: title).size(withAttributes: [.font: font]).width)
            let maxTitleWidth = max(36, availableWidth - tagWidth - gap)
            let drawnTitleWidth = min(measuredTitle, maxTitleWidth)
            drawText(title, in: NSRect(x: x, y: y, width: drawnTitleWidth + 2, height: height), font: font, color: .labelColor)

            let pillRect = NSRect(x: x + drawnTitleWidth + gap, y: pillY, width: tagWidth, height: 16)
            drawRoundedRect(
                pillRect,
                fill: NSColor.controlAccentColor.withAlphaComponent(0.16),
                stroke: NSColor.controlAccentColor.withAlphaComponent(0.32),
                radius: 4.5,
                lineWidth: 0.5
            )
            drawText(
                tag,
                in: NSRect(x: pillRect.minX, y: pillRect.minY + 1.5, width: pillRect.width, height: 13),
                font: tagFont,
                color: .controlAccentColor,
                alignment: .center
            )
        } else {
            drawText(title, in: NSRect(x: x, y: y, width: availableWidth, height: height), font: font, color: .labelColor)
        }
    }

    @discardableResult
    private func drawCreditsBadge(account: AccountQuotaSnapshot, y: CGFloat) -> NSRect {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let fill = isDark ? NSColor.white.withAlphaComponent(0.06) : NSColor.black.withAlphaComponent(0.04)
        let stroke = isDark ? NSColor.white.withAlphaComponent(0.10) : NSColor.black.withAlphaComponent(0.06)
        let text = AppText.officialCreditsBalance(account.credits)
        let font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)
        let dimmed = account.credits == nil || account.creditsFreshness?.isStale == true || account.creditsFreshness?.error != nil
        let textColor = dimmed ? NSColor.secondaryLabelColor : NSColor.labelColor
        let horizontalInset: CGFloat = 8
        let maxBadgeWidth = min(224, max(90, bounds.width - 156))
        let measuredWidth = ceil(NSString(string: text).size(withAttributes: [.font: font]).width)
        let badgeWidth = min(maxBadgeWidth, measuredWidth + horizontalInset * 2)
        let badgeRect = NSRect(x: bounds.width - 12 - badgeWidth, y: y, width: badgeWidth, height: 20)
        drawRoundedRect(badgeRect, fill: fill, stroke: stroke, radius: 6, lineWidth: 0.5)
        drawText(
            text,
            in: NSRect(x: badgeRect.minX + horizontalInset, y: badgeRect.minY + 3, width: badgeRect.width - horizontalInset * 2, height: 15),
            font: font,
            color: textColor,
            alignment: .right
        )
        return badgeRect
    }

    private func drawQuotaRow(label: String, account: AccountQuotaSnapshot, y: CGFloat) {
        let window = account.weeklyWindow
        let remaining = window?.remainingPercent
        let colors = account.quotaFreshness?.isStale == true || account.quotaFreshness?.error != nil
            ? (start: NSColor.tertiaryLabelColor, end: NSColor.tertiaryLabelColor) : gradientColors(for: remaining)
        let value = remaining.map { "\($0)%" } ?? "--"
        let reset = formatResetDisplay(window)
        let rightLabel = reset.isEmpty ? value : "\(value) · \(reset)"

        drawText(label, in: NSRect(x: 12, y: y, width: 120, height: 16), font: .systemFont(ofSize: 11, weight: .semibold), color: NSColor.secondaryLabelColor)
        drawText(rightLabel, in: NSRect(x: 132, y: y, width: bounds.width - 144, height: 16), font: .monospacedDigitSystemFont(ofSize: 11, weight: .semibold), color: NSColor.labelColor, alignment: .right)

        let barRect = NSRect(x: 12, y: y + 21, width: bounds.width - 24, height: 5)
        drawRoundedRect(barRect, fill: NSColor.separatorColor.withAlphaComponent(0.2), stroke: .clear, radius: 2.5)

        if let remaining {
            let fillWidth = max(0, min(1, CGFloat(remaining) / 100)) * barRect.width
            if fillWidth > 0 {
                let fillRect = NSRect(x: barRect.minX, y: barRect.minY, width: fillWidth, height: barRect.height)
                let path = NSBezierPath(roundedRect: fillRect, xRadius: 2.5, yRadius: 2.5)
                if let gradient = NSGradient(starting: colors.start, ending: colors.end) {
                    gradient.draw(in: path, angle: 0.0)
                } else {
                    colors.start.setFill()
                    path.fill()
                }
            }
        }

        let budget = Self.resolvedForecast(for: account, config: configuration)?.budgetRemainingPercent
            ?? account.weeklyWindow.flatMap { QuotaForecastEngine.budgetRemainingPercent(window: $0) }
        if let budget {
            let ratio = max(0, min(1, CGFloat(budget) / 100))
            let markerX = barRect.minX + ratio * barRect.width
            let markerColor = NSColor.labelColor.withAlphaComponent(0.78)
            let marker = NSBezierPath()
            marker.move(to: NSPoint(x: markerX, y: barRect.minY - 2))
            marker.line(to: NSPoint(x: markerX, y: barRect.maxY + 2))
            marker.lineWidth = 1.5
            markerColor.setStroke()
            marker.stroke()
        }
    }

    private func drawResetCreditsSection(_ snapshot: ResetCreditsSnapshot?, freshness: DataFreshness?, y: CGFloat) {
        let secondaryColor = NSColor.secondaryLabelColor
        let availableCount = snapshot?.availableCount ?? 0
        let staleOrError = freshness?.isStale == true || freshness?.error != nil
        let accent: NSColor = (!staleOrError && availableCount > 0) ? .systemOrange : secondaryColor

        drawSymbol("ticket.fill", in: NSRect(x: 12, y: y + 1, width: 14, height: 14), color: secondaryColor)
        drawText(AppText.resetCreditsTitle, in: NSRect(x: 32, y: y, width: 140, height: 16), font: .systemFont(ofSize: 10.5, weight: .semibold), color: secondaryColor)

        let summary = snapshot?.display?.summaryLabel ?? AppText.availableCount(snapshot?.availableCount)
        drawText(summary, in: NSRect(x: 172, y: y, width: bounds.width - 184, height: 16), font: .monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold), color: accent, alignment: .right)
    }

    private func drawForecast(_ forecast: QuotaForecast?, y: CGFloat) {
        guard let forecast else {
            drawSymbol("waveform.path.ecg", in: NSRect(x: 12, y: y, width: 14, height: 14), color: .tertiaryLabelColor)
            drawText(AppText.quotaForecastLabelPlaceholder, in: NSRect(x: 32, y: y - 1, width: bounds.width - 44, height: 16), font: .systemFont(ofSize: 10.5, weight: .medium), color: .secondaryLabelColor)
            return
        }

        let color: NSColor
        let symbol: String
        switch forecast.status {
        case .exhausted:
            color = .systemRed
            symbol = "exclamationmark.circle.fill"
        case .atRisk:
            color = .systemOrange
            symbol = "exclamationmark.triangle.fill"
        case .onPace:
            color = .systemGreen
            symbol = "checkmark.circle.fill"
        case .insufficientData:
            color = .secondaryLabelColor
            symbol = "waveform.path.ecg"
        }
        drawSymbol(symbol, in: NSRect(x: 12, y: y, width: 14, height: 14), color: color)
        drawText(AppText.quotaForecastLabel(forecast), in: NSRect(x: 32, y: y - 1, width: bounds.width - 44, height: 16), font: .systemFont(ofSize: 10.5, weight: .medium), color: color)
    }

    private func drawWeeklyQuotaCost(_ estimate: WeeklyQuotaCostEstimate?, y: CGFloat, dimmed: Bool = false) {
        let hasValue = estimate?.estimatedQuotaUSD != nil
        let color: NSColor = (!hasValue || dimmed) ? .secondaryLabelColor : .labelColor
        let symbolColor: NSColor = dimmed ? .tertiaryLabelColor : .systemTeal
        drawSymbol("dollarsign.circle.fill", in: NSRect(x: 12, y: y, width: 14, height: 14), color: symbolColor)
        drawText(
            AppText.weeklyQuotaEstimatedCost(estimate),
            in: NSRect(x: 32, y: y - 1, width: bounds.width - 44, height: 16),
            font: .systemFont(ofSize: 10.5, weight: .medium),
            color: color
        )
    }

    private func gradientColors(for remaining: Int?) -> (start: NSColor, end: NSColor) {
        guard let remaining else {
            return (NSColor.tertiaryLabelColor, NSColor.tertiaryLabelColor)
        }
        if remaining <= 10 {
            return (NSColor(red: 0.92, green: 0.30, blue: 0.26, alpha: 1.0), NSColor(red: 0.82, green: 0.20, blue: 0.16, alpha: 1.0))
        }
        if remaining <= 25 {
            return (NSColor(red: 0.95, green: 0.77, blue: 0.06, alpha: 1.0), NSColor(red: 0.90, green: 0.65, blue: 0.04, alpha: 1.0))
        }
        return (NSColor(red: 0.15, green: 0.80, blue: 0.44, alpha: 1.0), NSColor(red: 0.18, green: 0.70, blue: 0.35, alpha: 1.0))
    }

    private func formatResetDisplay(_ window: RateLimitWindow?) -> String {
        guard let date = window?.resetDate else { return "" }
        return AppText.resetDisplay(date, includeDate: true)
    }

    private func drawRoundedRect(_ rect: NSRect, fill: NSColor, stroke: NSColor, radius: CGFloat, lineWidth: CGFloat = 1) {
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        fill.setFill()
        path.fill()
        if stroke != .clear {
            stroke.setStroke()
            path.lineWidth = lineWidth
            path.stroke()
        }
    }

    private func drawText(_ text: String, in rect: NSRect, font: NSFont, color: NSColor, alignment: NSTextAlignment = .left) {
        MenuDrawing.drawText(text, in: rect, font: font, color: color, alignment: alignment)
    }

    private func drawSymbol(_ name: String, in rect: NSRect, color: NSColor) {
        MenuDrawing.drawSymbol(name, in: rect, color: color)
    }
}

class RateLimitsCardView: PopoverCardView {
    private let drawingView = RateLimitsDrawingView()

    override func setupCard() {
        super.setupCard()
        drawingView.frame = bounds
        drawingView.autoresizingMask = [.width, .height]
        addSubview(drawingView)
    }

    func update(_ configuration: AccountCardConfiguration) {
        drawingView.update(configuration)
    }
}
