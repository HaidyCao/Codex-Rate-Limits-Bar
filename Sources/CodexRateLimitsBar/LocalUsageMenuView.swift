import AppKit
import CodexRateLimitsCore
import Foundation

final class LocalUsageMenuView: NSView {
    private let cardView = LocalUsageCardView()
    var onOpenDetails: (() -> Void)? {
        didSet { cardView.onOpenDetails = onOpenDetails }
    }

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

    func update(_ snapshot: LocalUsageSnapshot?, freshness: DataFreshness) {
        let h = Self.height(for: snapshot, freshness: freshness)
        setFrameSize(NSSize(width: frame.width, height: h))
        cardView.frame = NSRect(x: 16, y: 4, width: bounds.width - 32, height: h - 8)
        cardView.update(snapshot, freshness: freshness)
    }

    static func height(for snapshot: LocalUsageSnapshot?, freshness: DataFreshness?) -> CGFloat {
        LocalUsageDrawingView.cardHeight(for: snapshot, freshness: freshness) + 8
    }
}

class LocalUsageDrawingView: NSView {
    var onOpenDetails: (() -> Void)?
    private var freshness: DataFreshness?
    private var snapshot: LocalUsageSnapshot?
    private lazy var detailViews: [NSView] = (0..<5).map { _ in
        let view = NSView()
        addSubview(view)
        return view
    }

    private struct LayoutMetrics {
        let standardAPIRect: NSRect
        let creditsRowRect: NSRect
        let scanWarningY: CGFloat?
        let assumptionsY: CGFloat?
        let autoReviewY: CGFloat?
        let unpricedY: CGFloat?
        let configErrorY: CGFloat?
        let footerY: CGFloat
        let freshnessY: CGFloat?
        let cardHeight: CGFloat
    }

    override var isFlipped: Bool {
        true
    }

    static func cardHeight(for snapshot: LocalUsageSnapshot?, freshness: DataFreshness?) -> CGFloat {
        computeLayout(width: 408, snapshot: snapshot, freshness: freshness).cardHeight
    }

    private static func hasScanWarning(_ snapshot: LocalUsageSnapshot?) -> Bool {
        guard let snapshot else { return false }
        return snapshot.diagnostics?.status.isIncomplete == true
            || snapshot.diagnostics?.status == .unavailable
            || snapshot.persistence?.status == .pending
    }

    private static func visibleAssumptionsText(_ snapshot: LocalUsageSnapshot?) -> String? {
        guard let assumptions = snapshot?.billingAssumptions,
              assumptions.totalTokens > 0,
              assumptions.apiPercent > 0 || assumptions.creditPercent > 0 else { return nil }
        return AppText.billingAssumptions(assumptions)
    }

    private static func visibleAutoReviewText(_ snapshot: LocalUsageSnapshot?) -> String? {
        let text = snapshot?.display?.autoReviewSummaryLabel ?? AppText.autoReviewSummary(snapshot?.autoReviewUsage)
        return (text?.isEmpty == false) ? text : nil
    }

    private static func visibleUnpricedText(_ snapshot: LocalUsageSnapshot?) -> String? {
        let text = snapshot?.display?.unpricedSummaryLabel
            ?? AppText.unpricedSummary(snapshot?.unpricedUsage)
            ?? AppText.unpricedModels(cost: snapshot?.todayCost, credits: snapshot?.todayCredits)
        return (text?.isEmpty == false) ? text : nil
    }

    private static func hasAbnormalFreshness(_ freshness: DataFreshness?) -> Bool {
        guard let freshness else { return false }
        return freshness.status != .success || freshness.isStale
    }

    private static func computeLayout(
        width: CGFloat,
        snapshot: LocalUsageSnapshot?,
        freshness: DataFreshness?
    ) -> LayoutMetrics {
        let standardAPIRect = NSRect(x: width - 152, y: 10, width: 140, height: 52)
        let creditsRowRect = NSRect(x: 12, y: 152, width: width - 24, height: 18)
        var nextY: CGFloat = 174

        var scanWarningY: CGFloat?
        if hasScanWarning(snapshot) {
            scanWarningY = nextY
            nextY += 17
        }
        var assumptionsY: CGFloat?
        if visibleAssumptionsText(snapshot) != nil {
            assumptionsY = nextY
            nextY += 17
        }
        var autoReviewY: CGFloat?
        if visibleAutoReviewText(snapshot) != nil {
            autoReviewY = nextY
            nextY += 17
        }
        var unpricedY: CGFloat?
        if visibleUnpricedText(snapshot) != nil {
            unpricedY = nextY
            nextY += 17
        }
        var configErrorY: CGFloat?
        if snapshot?.pricing?.configurationError != nil {
            configErrorY = nextY
            nextY += 17
        }

        let footerY = nextY + 1
        nextY += 17

        var freshnessY: CGFloat?
        if hasAbnormalFreshness(freshness) {
            freshnessY = nextY
            nextY += 17
        }

        return LayoutMetrics(
            standardAPIRect: standardAPIRect,
            creditsRowRect: creditsRowRect,
            scanWarningY: scanWarningY,
            assumptionsY: assumptionsY,
            autoReviewY: autoReviewY,
            unpricedY: unpricedY,
            configErrorY: configErrorY,
            footerY: footerY,
            freshnessY: freshnessY,
            cardHeight: nextY + 8
        )
    }

    override func layout() {
        super.layout()
        layoutDetailViews()
    }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard bounds.contains(point), let onOpenDetails else {
            super.mouseUp(with: event)
            return
        }
        enclosingMenuItem?.menu?.cancelTracking()
        DispatchQueue.main.async {
            onOpenDetails()
        }
    }

    private func layoutDetailViews() {
        let metrics = Self.computeLayout(width: bounds.width, snapshot: snapshot, freshness: freshness)
        let rowWidth = max(0, bounds.width - 24)
        let frames = [
            metrics.standardAPIRect,
            metrics.creditsRowRect,
            metrics.unpricedY.map { NSRect(x: 12, y: $0, width: rowWidth, height: 16) } ?? .zero,
            NSRect(x: 12, y: metrics.configErrorY ?? metrics.footerY, width: rowWidth, height: 16),
            metrics.autoReviewY.map { NSRect(x: 12, y: $0, width: rowWidth, height: 16) } ?? .zero,
        ]
        for (view, frame) in zip(detailViews, frames) { view.frame = frame }
    }

    func update(_ snapshot: LocalUsageSnapshot?, freshness: DataFreshness) {
        self.snapshot = snapshot
        self.freshness = freshness
        toolTip = [snapshot.map(AppText.scanDetails), snapshot?.display?.pricingBasisDetails ?? AppText.pricingBasisDetails,
                   AppText.freshnessDetails(freshness, source: .localUsage)]
            .compactMap { $0 }.joined(separator: "\n")
        let unavailable = snapshot == nil || snapshot?.diagnostics?.status == .unavailable
        detailViews[0].toolTip = [AppText.todayEstimatedCost(unavailable ? nil : snapshot?.todayCost),
                                  AppText.apiEstimateDetails,
                                  AppText.autoReviewDetails(snapshot?.autoReviewUsage)].compactMap { $0 }.joined(separator: "\n")
        detailViews[1].toolTip = [AppText.todayEstimatedCredits(unavailable ? nil : snapshot?.todayCredits),
                                  AppText.pricingCoverage(cost: snapshot?.todayCost, credits: snapshot?.todayCredits),
                                  AppText.creditsEstimateDetails].joined(separator: "\n")
        detailViews[2].toolTip = [AppText.unpricedSummary(snapshot?.unpricedUsage),
                                  AppText.unpricedUsageDetails(snapshot?.unpricedUsage),
                                  AppText.unpricedModels(cost: snapshot?.todayCost, credits: snapshot?.todayCredits)]
            .compactMap { $0 }.joined(separator: "\n")
        detailViews[3].toolTip = AppText.pricingDetails(snapshot?.pricing)
        detailViews[4].toolTip = AppText.autoReviewDetails(snapshot?.autoReviewUsage)
        layoutDetailViews()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        let metrics = Self.computeLayout(width: bounds.width, snapshot: snapshot, freshness: freshness)
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let labelColor = freshness?.isStale == true || freshness?.error != nil ? NSColor.secondaryLabelColor : NSColor.labelColor
        let secondaryColor = NSColor.secondaryLabelColor

        let blue = NSColor.systemBlue
        let purple = NSColor.systemPurple
        let green = NSColor.systemGreen

        let subCardFill = isDark ? NSColor.white.withAlphaComponent(0.055) : NSColor.black.withAlphaComponent(0.035)
        let subCardStroke = isDark ? NSColor.white.withAlphaComponent(0.08) : NSColor.black.withAlphaComponent(0.05)

        let totalTokens = snapshot?.totalTokens ?? 0
        let inputTokens = snapshot?.inputTokens ?? 0
        let cachedInputTokens = snapshot?.cachedInputTokens ?? 0
        let cacheWriteInputTokens = snapshot?.cacheWriteInputTokens ?? 0
        let newInputTokens = max(0, max(0, inputTokens - cachedInputTokens) - cacheWriteInputTokens)
        let outputTokens = snapshot?.outputTokens ?? 0
        let eventCount = snapshot?.eventCount ?? 0
        let cacheHitPercent = snapshot?.cacheHitPercent

        // Header + subtle "Details ›" affordance
        drawSymbol("cpu.fill", in: NSRect(x: 12, y: 12, width: 14, height: 14), color: secondaryColor)
        let titleFont = NSFont.systemFont(ofSize: 12, weight: .bold)
        let titleText = AppText.localUsageTitle
        let titleWidth = ceil(NSString(string: titleText).size(withAttributes: [.font: titleFont]).width)
        let maxTitleWidth = max(80, metrics.standardAPIRect.minX - 90)
        let drawnTitleWidth = min(titleWidth, maxTitleWidth)
        drawText(titleText, in: NSRect(x: 32, y: 10, width: drawnTitleWidth + 2, height: 18), font: titleFont, color: labelColor)

        let actionText = AppText.usageDetailsAction
        let actionFont = NSFont.systemFont(ofSize: 10, weight: .semibold)
        let actionTextWidth = ceil(NSString(string: actionText).size(withAttributes: [.font: actionFont]).width)
        let pillWidth = actionTextWidth + 12
        let actionX = 32 + drawnTitleWidth + 8
        if actionX + pillWidth <= metrics.standardAPIRect.minX - 6 {
            let pillRect = NSRect(x: actionX, y: 10.5, width: pillWidth, height: 16)
            drawSubCard(
                pillRect,
                fill: NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.16 : 0.10),
                stroke: NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.36 : 0.24),
                radius: 8
            )
            drawText(
                actionText,
                in: NSRect(x: pillRect.minX, y: pillRect.minY + 1.5, width: pillRect.width, height: 13),
                font: actionFont,
                color: .controlAccentColor,
                alignment: .center
            )
        }

        let unavailable = snapshot == nil || snapshot?.diagnostics?.status == .unavailable
        let breakdownUnavailable = unavailable || snapshot?.hasIncompleteTokenBreakdown == true
        let rawTotal = unavailable ? "--" : formatRawNumber(totalTokens)
        let rawFont = NSFont.monospacedDigitSystemFont(ofSize: 27, weight: .bold)
        let rawWidth = ceil(NSString(string: rawTotal).size(withAttributes: [.font: rawFont]).width)
        drawText(rawTotal, in: NSRect(x: 12, y: 31, width: min(rawWidth + 4, bounds.width - 176), height: 34), font: rawFont, color: labelColor)

        // Compact Standard API sub-card
        let requestRect = metrics.standardAPIRect
        drawSubCard(requestRect, fill: subCardFill, stroke: subCardStroke, radius: 8)
        drawText(AppText.todayEstimatedCostCardTitle(requests: eventCount), in: NSRect(x: requestRect.minX + 10, y: requestRect.minY + 7, width: requestRect.width - 20, height: 14), font: .systemFont(ofSize: 10, weight: .semibold), color: secondaryColor)
        let amount = unavailable ? nil : snapshot?.todayCost?.estimatedCostUSD
        let cost = USDFormatter.string(amount)
        let costSuffix = amount == nil ? "" : snapshot?.diagnostics?.status == .partial ? "*" : snapshot?.todayCost?.isPartial == true ? "+" : ""
        drawText("\(cost)\(costSuffix)", in: NSRect(x: requestRect.minX + 10, y: requestRect.minY + 23, width: requestRect.width - 20, height: 22), font: .monospacedDigitSystemFont(ofSize: 17, weight: .bold), color: labelColor)

        // Slim 2x2 metric grid (32px rows, 6px gap)
        let padding: CGFloat = 12
        let gap: CGFloat = 6
        let gridWidth = bounds.width - padding * 2
        let cardWidth = floor((gridWidth - gap) / 2)
        let cardHeight: CGFloat = 32
        let rowOneY: CGFloat = 68
        let rowTwoY: CGFloat = 106

        let rect1 = NSRect(x: padding, y: rowOneY, width: cardWidth, height: cardHeight)
        drawSlimMetricCard(rect1, title: AppText.newInput, value: breakdownUnavailable ? "--" : TokenAmountFormatter.compact(newInputTokens, maximumFractionDigits: 1), tint: blue, fill: subCardFill, stroke: subCardStroke)

        let rect2 = NSRect(x: padding + cardWidth + gap, y: rowOneY, width: cardWidth, height: cardHeight)
        drawSlimMetricCard(rect2, title: AppText.output, value: breakdownUnavailable ? "--" : TokenAmountFormatter.compact(outputTokens, maximumFractionDigits: 1), tint: purple, fill: subCardFill, stroke: subCardStroke)

        let rect3 = NSRect(x: padding, y: rowTwoY, width: cardWidth, height: cardHeight)
        drawSlimMetricCard(rect3, title: AppText.hit, value: breakdownUnavailable ? "--" : TokenAmountFormatter.compact(cachedInputTokens, maximumFractionDigits: 2), tint: green, fill: subCardFill, stroke: subCardStroke)

        let rect4 = NSRect(x: padding + cardWidth + gap, y: rowTwoY, width: cardWidth, height: cardHeight)
        drawSlimCacheHitCard(rect4, percent: breakdownUnavailable ? nil : cacheHitPercent, fill: subCardFill, stroke: subCardStroke, tint: green)

        // Subtle divider before valuation & diagnostics
        let divider = NSBezierPath()
        divider.move(to: NSPoint(x: 12, y: 145))
        divider.line(to: NSPoint(x: bounds.width - 12, y: 145))
        divider.lineWidth = 0.5
        NSColor.separatorColor.withAlphaComponent(0.35).setStroke()
        divider.stroke()

        // Merged 1-line Credits equivalent (left) + compact coverage (right)
        let coverageText = AppText.compactPricingCoverage(cost: snapshot?.todayCost, credits: snapshot?.todayCredits)
        let coverageFont = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        let coverageWidth = min(156, ceil(NSString(string: coverageText).size(withAttributes: [.font: coverageFont]).width) + 2)
        let creditsRect = metrics.creditsRowRect
        drawText(
            AppText.todayEstimatedCredits(unavailable ? nil : snapshot?.todayCredits),
            in: NSRect(x: creditsRect.minX, y: creditsRect.minY, width: max(80, creditsRect.width - coverageWidth - 8), height: 18),
            font: .monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold),
            color: labelColor
        )
        drawText(
            coverageText,
            in: NSRect(x: creditsRect.maxX - coverageWidth, y: creditsRect.minY + 1, width: coverageWidth, height: 16),
            font: coverageFont,
            color: secondaryColor,
            alignment: .right
        )

        // Conditional alert / info lines (0px when empty)
        let fullWidth = bounds.width - 24
        if let y = metrics.scanWarningY {
            drawText(AppText.localScanStatus(snapshot), in: NSRect(x: 12, y: y, width: fullWidth, height: 16), font: .systemFont(ofSize: 10.5, weight: .medium), color: .systemOrange)
        }
        if let y = metrics.assumptionsY, let text = Self.visibleAssumptionsText(snapshot) {
            drawText(text, in: NSRect(x: 12, y: y, width: fullWidth, height: 16), font: .systemFont(ofSize: 10), color: secondaryColor)
        }
        if let y = metrics.autoReviewY, let text = Self.visibleAutoReviewText(snapshot) {
            drawText(text, in: NSRect(x: 12, y: y, width: fullWidth, height: 16), font: .systemFont(ofSize: 10), color: secondaryColor)
        }
        if let y = metrics.unpricedY, let text = Self.visibleUnpricedText(snapshot) {
            drawText(text, in: NSRect(x: 12, y: y, width: fullWidth, height: 16), font: .systemFont(ofSize: 10), color: secondaryColor)
        }
        if let y = metrics.configErrorY {
            drawText(AppText.pricingConfigurationWarning, in: NSRect(x: 12, y: y, width: fullWidth, height: 16), font: .systemFont(ofSize: 10, weight: .medium), color: .systemOrange)
        }

        // Single-line compact footer: rate card version + non-actual-billing note
        let version = AppText.pricingVersion(snapshot?.pricing)
        let footerParts = [version, AppText.creditsEstimateNote].filter { !$0.isEmpty }
        drawText(footerParts.joined(separator: " · "), in: NSRect(x: 12, y: metrics.footerY, width: fullWidth, height: 15), font: .systemFont(ofSize: 9), color: secondaryColor)

        if let y = metrics.freshnessY {
            drawText(AppText.freshnessSummary(freshness, source: .localUsage), in: NSRect(x: 12, y: y, width: fullWidth, height: 15), font: .systemFont(ofSize: 9), color: secondaryColor)
        }
    }

    private func drawSubCard(_ rect: NSRect, fill: NSColor, stroke: NSColor, radius: CGFloat = 8) {
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        fill.setFill()
        path.fill()
        stroke.setStroke()
        path.lineWidth = 0.5
        path.stroke()
    }

    private func drawSlimMetricCard(_ rect: NSRect, title: String, value: String, tint: NSColor, fill: NSColor, stroke: NSColor) {
        drawSubCard(rect, fill: fill, stroke: stroke, radius: 8)
        drawVerticalAccentBar(in: rect, color: tint)
        let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 13.5, weight: .bold)
        let valueWidth = min(rect.width * 0.52, ceil(NSString(string: value).size(withAttributes: [.font: valueFont]).width) + 4)
        drawText(
            title,
            in: NSRect(x: rect.minX + 11, y: rect.minY + 8, width: max(36, rect.width - valueWidth - 24), height: 16),
            font: .systemFont(ofSize: 10.5, weight: .semibold),
            color: .secondaryLabelColor
        )
        drawText(
            value,
            in: NSRect(x: rect.maxX - valueWidth - 10, y: rect.minY + 7, width: valueWidth, height: 18),
            font: valueFont,
            color: .labelColor,
            alignment: .right
        )
    }

    private func drawSlimCacheHitCard(_ rect: NSRect, percent: Double?, fill: NSColor, stroke: NSColor, tint: NSColor) {
        drawSubCard(rect, fill: fill, stroke: stroke, radius: 8)
        drawText(AppText.cacheHitRate, in: NSRect(x: rect.minX + 10, y: rect.minY + 5, width: rect.width - 70, height: 14), font: .systemFont(ofSize: 10.5, weight: .semibold), color: .secondaryLabelColor)
        drawText(formatPercent(percent), in: NSRect(x: rect.maxX - 60, y: rect.minY + 5, width: 50, height: 14), font: .monospacedDigitSystemFont(ofSize: 11, weight: .bold), color: tint, alignment: .right)

        let barRect = NSRect(x: rect.minX + 10, y: rect.minY + 23, width: rect.width - 20, height: 3.5)
        let pathBg = NSBezierPath(roundedRect: barRect, xRadius: 1.75, yRadius: 1.75)
        NSColor.separatorColor.withAlphaComponent(0.2).setFill()
        pathBg.fill()

        if let percent {
            let width = max(0, min(1, percent / 100)) * barRect.width
            if width > 0 {
                let fillRect = NSRect(x: barRect.minX, y: barRect.minY, width: width, height: barRect.height)
                let pathFill = NSBezierPath(roundedRect: fillRect, xRadius: 1.75, yRadius: 1.75)
                let startCol = NSColor(red: 0.0, green: 0.8, blue: 0.6, alpha: 1.0)
                let endCol = NSColor(red: 0.0, green: 0.6, blue: 0.5, alpha: 1.0)
                if let gradient = NSGradient(starting: startCol, ending: endCol) {
                    gradient.draw(in: pathFill, angle: 0.0)
                } else {
                    tint.withAlphaComponent(0.9).setFill()
                    pathFill.fill()
                }
            }
        }
    }

    private func drawVerticalAccentBar(in rect: NSRect, color: NSColor) {
        color.withAlphaComponent(0.85).setFill()
        let bar = NSBezierPath(roundedRect: NSRect(x: rect.minX + 1.5, y: rect.minY + 7, width: 3, height: rect.height - 14), xRadius: 1.5, yRadius: 1.5)
        bar.fill()
    }

    private func drawText(_ text: String, in rect: NSRect, font: NSFont, color: NSColor, alignment: NSTextAlignment = .left) {
        MenuDrawing.drawText(text, in: rect, font: font, color: color, alignment: alignment)
    }

    private func drawSymbol(_ name: String, in rect: NSRect, color: NSColor) {
        MenuDrawing.drawSymbol(name, in: rect, color: color)
    }

    private func formatRawNumber(_ value: Int64) -> String {
        MenuDrawing.formatRawNumber(value)
    }

    private func formatPercent(_ percent: Double?) -> String {
        MenuDrawing.formatPercent(percent)
    }
}

class LocalUsageCardView: PopoverCardView {
    private let drawingView = LocalUsageDrawingView()
    var onOpenDetails: (() -> Void)? {
        didSet { drawingView.onOpenDetails = onOpenDetails }
    }

    override func setupCard() {
        super.setupCard()
        drawingView.frame = bounds
        drawingView.autoresizingMask = [.width, .height]
        addSubview(drawingView)
    }

    func update(_ snapshot: LocalUsageSnapshot?, freshness: DataFreshness) {
        drawingView.update(snapshot, freshness: freshness)
    }
}
