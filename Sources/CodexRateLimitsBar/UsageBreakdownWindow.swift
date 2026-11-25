import AppKit
import CodexRateLimitsCore
import Foundation

@MainActor
final class UsageBreakdownWindow: NSWindowController {
    let breakdownView: UsageBreakdownView

    init(report: AccountUsageBreakdownReport, onRefresh: @escaping () -> Void) {
        breakdownView = UsageBreakdownView(report: report)
        breakdownView.onRefresh = onRefresh
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 740, height: 580),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = AppText.usageBreakdownTitle
        window.minSize = NSSize(width: 640, height: 460)
        window.contentView = breakdownView
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.center()
    }

    required init?(coder: NSCoder) { nil }

    func update(report: AccountUsageBreakdownReport) {
        breakdownView.update(report: report)
    }
}

@MainActor
final class UsageBreakdownView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    var onRefresh: (() -> Void)?

    private var report: AccountUsageBreakdownReport
    private(set) var selectedAccountID = "all"
    private var sortKey = SortKey.tokens
    private var sortAscending = false
    private var isSyncingAccountSelection = false

    private let titleLabel = NSTextField(labelWithString: AppText.usageBreakdownTitle)
    private let dateLabel = NSTextField(labelWithString: "")
    private let refreshButton = NSButton(title: AppText.refreshNow, target: nil, action: nil)

    private let tokensCard = UsageSummaryMetricCard(title: AppText.totalTokensTitle, accent: .systemBlue)
    private let creditsCard = UsageSummaryMetricCard(title: AppText.estimatedCreditsTitle, accent: .systemOrange)
    private let apiCard = UsageSummaryMetricCard(title: AppText.apiValueTitle, accent: .systemTeal)
    private let tokenCompositionLabel = NSTextField(labelWithString: "")

    private let accountsHeaderLabel = NSTextField(labelWithString: AppText.byAccountSectionTitle)
    private let accountsHintLabel = NSTextField(labelWithString: AppText.clickAccountRowHint())
    private let accountsScroll = NSScrollView()
    private let accountsTable = NSTableView()

    private let modelsHeaderLabel = NSTextField(labelWithString: AppText.byModelSectionTitle)
    private let modelsScopeLabel = NSTextField(labelWithString: "")
    private let modelsScroll = NSScrollView()
    private let modelsTable = NSTableView()
    private let emptyModelsLabel = NSTextField(labelWithString: AppText.noModelUsageToday)

    private let footerLabel = NSTextField(wrappingLabelWithString: "")

    private enum SortKey {
        static let model = "model"
        static let tokens = "tokens"
        static let credits = "credits"
        static let api = "api"
    }

    private enum ColumnID {
        static let accountName = NSUserInterfaceItemIdentifier("accountName")
        static let accountTokens = NSUserInterfaceItemIdentifier("accountTokens")
        static let accountCredits = NSUserInterfaceItemIdentifier("accountCredits")
        static let accountAPI = NSUserInterfaceItemIdentifier("accountAPI")

        static let modelName = NSUserInterfaceItemIdentifier("modelName")
        static let modelTokens = NSUserInterfaceItemIdentifier("modelTokens")
        static let modelCredits = NSUserInterfaceItemIdentifier("modelCredits")
        static let modelAPI = NSUserInterfaceItemIdentifier("modelAPI")
    }

    init(report: AccountUsageBreakdownReport) {
        self.report = report
        super.init(frame: NSRect(x: 0, y: 0, width: 740, height: 580))
        setupViews()
        applyReport()
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }

    var activeSelection: AccountUsageBreakdown {
        if selectedAccountID != "all", let matched = report.accounts.first(where: { $0.id == selectedAccountID }) {
            return matched
        }
        return report.all
    }

    private var shouldShowAccountsTable: Bool {
        report.accounts.count > 1
    }

    private var accountTableRows: [AccountUsageBreakdown] {
        shouldShowAccountsTable ? [report.all] + report.accounts : []
    }

    var displayedAccountCount: Int {
        accountTableRows.count
    }

    var displayedModelCount: Int {
        sortedModels.count
    }

    var displayedModels: [UsageModelBreakdown] {
        sortedModels
    }

    private var sortedModels: [UsageModelBreakdown] {
        activeSelection.models.sorted { lhs, rhs in
            switch sortKey {
            case SortKey.model:
                let cmp = lhs.model.localizedCaseInsensitiveCompare(rhs.model)
                if cmp == .orderedSame { return lhs.totalTokens > rhs.totalTokens }
                return sortAscending ? (cmp == .orderedAscending) : (cmp == .orderedDescending)
            case SortKey.credits:
                return compareOptionalMetric(
                    lhs: lhs.isFreeSafetyCheck ? 0 : lhs.estimatedCredits,
                    rhs: rhs.isFreeSafetyCheck ? 0 : rhs.estimatedCredits,
                    lhsTokens: lhs.totalTokens,
                    rhsTokens: rhs.totalTokens,
                    lhsModel: lhs.model,
                    rhsModel: rhs.model
                )
            case SortKey.api:
                return compareOptionalMetric(
                    lhs: lhs.isAPINotApplicable ? nil : lhs.estimatedCostUSD,
                    rhs: rhs.isAPINotApplicable ? nil : rhs.estimatedCostUSD,
                    lhsTokens: lhs.totalTokens,
                    rhsTokens: rhs.totalTokens,
                    lhsModel: lhs.model,
                    rhsModel: rhs.model
                )
            default:
                if lhs.totalTokens != rhs.totalTokens {
                    return sortAscending ? lhs.totalTokens < rhs.totalTokens : lhs.totalTokens > rhs.totalTokens
                }
                return lhs.model < rhs.model
            }
        }
    }

    private func compareOptionalMetric(
        lhs: Double?,
        rhs: Double?,
        lhsTokens: Int64,
        rhsTokens: Int64,
        lhsModel: String,
        rhsModel: String
    ) -> Bool {
        switch (lhs, rhs) {
        case let (l?, r?):
            if l != r { return sortAscending ? l < r : l > r }
            if lhsTokens != rhsTokens { return lhsTokens > rhsTokens }
            return lhsModel < rhsModel
        case (_?, nil):
            return true
        case (nil, _?):
            return false
        case (nil, nil):
            if lhsTokens != rhsTokens { return lhsTokens > rhsTokens }
            return lhsModel < rhsModel
        }
    }

    func update(report: AccountUsageBreakdownReport) {
        self.report = report
        if selectedAccountID != "all" && !report.accounts.contains(where: { $0.id == selectedAccountID }) {
            selectedAccountID = "all"
        }
        applyReport()
    }

    func selectAccount(id: String) {
        if id == "all" || report.accounts.contains(where: { $0.id == id }) {
            selectedAccountID = id
            applyReport()
        }
    }

    func sortModels(by key: String, ascending: Bool) {
        sortKey = key
        sortAscending = ascending
        modelsTable.sortDescriptors = [NSSortDescriptor(key: key, ascending: ascending)]
        modelsTable.reloadData()
    }

    private func setupViews() {
        titleLabel.font = .systemFont(ofSize: 16, weight: .bold)
        dateLabel.font = .systemFont(ofSize: 11.5)
        dateLabel.textColor = .secondaryLabelColor

        refreshButton.bezelStyle = .rounded
        refreshButton.target = self
        refreshButton.action = #selector(refreshClicked)

        tokenCompositionLabel.lineBreakMode = .byTruncatingTail

        accountsHeaderLabel.font = .systemFont(ofSize: 12.5, weight: .semibold)
        accountsHintLabel.font = .systemFont(ofSize: 11)
        accountsHintLabel.textColor = .secondaryLabelColor
        accountsHintLabel.alignment = .right

        modelsHeaderLabel.font = .systemFont(ofSize: 12.5, weight: .semibold)
        modelsHeaderLabel.lineBreakMode = .byTruncatingTail
        modelsScopeLabel.font = .systemFont(ofSize: 11)
        modelsScopeLabel.textColor = .secondaryLabelColor
        modelsScopeLabel.alignment = .right
        modelsScopeLabel.lineBreakMode = .byTruncatingMiddle

        emptyModelsLabel.font = .systemFont(ofSize: 12)
        emptyModelsLabel.textColor = .secondaryLabelColor
        emptyModelsLabel.alignment = .center

        footerLabel.font = .systemFont(ofSize: 10.5)
        footerLabel.textColor = .secondaryLabelColor

        configureTable(
            accountsTable,
            scroll: accountsScroll,
            selectable: true,
            columns: [
                (ColumnID.accountName, AppText.columnAccount, 270, .left, nil),
                (ColumnID.accountTokens, AppText.columnTokens, 150, .right, nil),
                (ColumnID.accountCredits, AppText.columnCredits, 120, .right, nil),
                (ColumnID.accountAPI, AppText.columnAPICost, 125, .right, nil),
            ]
        )
        accountsTable.allowsEmptySelection = false

        configureTable(
            modelsTable,
            scroll: modelsScroll,
            selectable: false,
            columns: [
                (ColumnID.modelName, AppText.columnModel, 270, .left, SortKey.model),
                (ColumnID.modelTokens, AppText.columnTokens, 150, .right, SortKey.tokens),
                (ColumnID.modelCredits, AppText.columnCredits, 120, .right, SortKey.credits),
                (ColumnID.modelAPI, AppText.columnAPICost, 125, .right, SortKey.api),
            ]
        )
        modelsTable.sortDescriptors = [NSSortDescriptor(key: SortKey.tokens, ascending: false)]

        for view in [
            titleLabel, dateLabel, refreshButton,
            tokensCard, creditsCard, apiCard, tokenCompositionLabel,
            accountsHeaderLabel, accountsHintLabel, accountsScroll,
            modelsHeaderLabel, modelsScopeLabel, modelsScroll, emptyModelsLabel,
            footerLabel,
        ] {
            addSubview(view)
        }
    }

    private func configureTable(
        _ table: NSTableView,
        scroll: NSScrollView,
        selectable: Bool,
        columns: [(NSUserInterfaceItemIdentifier, String, CGFloat, NSTextAlignment, String?)]
    ) {
        table.dataSource = self
        table.delegate = self
        table.usesAlternatingRowBackgroundColors = false
        table.gridStyleMask = []
        table.rowHeight = 28
        table.intercellSpacing = NSSize(width: 8, height: 2)
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.selectionHighlightStyle = selectable ? .regular : .none
        if #available(macOS 11.0, *) {
            table.style = .inset
        }
        for (id, title, width, alignment, sortKey) in columns {
            let column = NSTableColumn(identifier: id)
            column.title = title
            column.width = width
            column.minWidth = min(90, width)
            column.headerCell.alignment = alignment
            if let sortKey {
                column.sortDescriptorPrototype = NSSortDescriptor(key: sortKey, ascending: false)
            }
            table.addTableColumn(column)
        }
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
    }

    private func applyReport() {
        dateLabel.stringValue = AppText.usageBreakdownDateSubtitle(report.localDate)

        let current = activeSelection
        let tokenDisplay = MenuDrawing.formatRawNumber(current.totalTokens)
        let hitText = current.cacheHitPercent.map { MenuDrawing.formatPercent($0) } ?? "--"
        let tokenSub: String
        if !current.isAllAccounts && report.accounts.count > 1 && report.all.totalTokens > 0 {
            let pct = Double(current.totalTokens) / Double(report.all.totalTokens) * 100
            tokenSub = "\(AppText.accountShareOfTotal(pct)) · \(AppText.totalRequests) \(current.eventCount)"
        } else if report.accounts.count > 1 {
            tokenSub = "\(current.title) · \(AppText.totalRequests) \(current.eventCount)"
        } else {
            tokenSub = "\(AppText.totalRequests) \(current.eventCount)"
        }
        tokensCard.update(value: tokenDisplay, subtitle: tokenSub)

        let compositionText = "\(AppText.newInput) \(TokenAmountFormatter.compact(current.newInputTokens, maximumFractionDigits: 1)) · \(AppText.hit) \(TokenAmountFormatter.compact(current.cachedInputTokens, maximumFractionDigits: 1)) (\(hitText)) · \(AppText.output) \(TokenAmountFormatter.compact(current.outputTokens, maximumFractionDigits: 1)) · \(AppText.totalRequests) \(current.eventCount)"
        tokensCard.toolTip = compositionText
        tokenCompositionLabel.attributedStringValue = makeCompositionAttributedText(current: current, hitText: hitText)
        tokenCompositionLabel.toolTip = [
            "\(AppText.newInput): \(MenuDrawing.formatRawNumber(current.newInputTokens))",
            "\(AppText.hit): \(MenuDrawing.formatRawNumber(current.cachedInputTokens)) (\(hitText))",
            "\(AppText.output): \(MenuDrawing.formatRawNumber(current.outputTokens))",
            "\(AppText.totalRequests): \(current.eventCount)",
        ].joined(separator: "\n")

        let creditsText = Self.formatCredits(current.estimatedCredits, partial: current.isCreditsPartial, exemptAll: current.totalTokens > 0 && current.creditExemptTokens == current.totalTokens)
        let creditsSub = AppText.coverageSubtitle(current.creditCoveragePercent)
        creditsCard.update(value: creditsText, subtitle: creditsSub)
        creditsCard.toolTip = AppText.creditsEstimateDetails

        let apiText = Self.formatAPI(current.estimatedCostUSD, partial: current.isAPIPartial, notApplicable: current.isAPINotApplicable)
        let apiSub = AppText.coverageSubtitle(current.apiCoveragePercent, notApplicable: current.isAPINotApplicable)
        apiCard.update(value: apiText, subtitle: apiSub)
        apiCard.toolTip = AppText.apiEstimateDetails

        let showAccounts = shouldShowAccountsTable
        accountsHeaderLabel.isHidden = !showAccounts
        accountsHintLabel.isHidden = !showAccounts
        accountsScroll.isHidden = !showAccounts

        modelsHeaderLabel.stringValue = showAccounts
            ? "\(AppText.byModelSectionTitle) · \(current.title)"
            : AppText.byModelSectionTitle
        modelsScopeLabel.stringValue = current.subtitle
        modelsScopeLabel.toolTip = current.subtitle
        emptyModelsLabel.isHidden = !current.models.isEmpty

        let version = AppText.pricingVersion(report.pricingMetadata)
        footerLabel.stringValue = [version, AppText.creditsEstimateNote].filter { !$0.isEmpty }.joined(separator: " · ")
        footerLabel.toolTip = AppText.pricingBasisDetails

        isSyncingAccountSelection = true
        accountsTable.reloadData()
        if showAccounts {
            let selectedRow = accountTableRows.firstIndex(where: { $0.id == selectedAccountID }) ?? 0
            accountsTable.selectRowIndexes(IndexSet(integer: selectedRow), byExtendingSelection: false)
        }
        isSyncingAccountSelection = false
        modelsTable.reloadData()
        needsLayout = true
    }

    private func makeCompositionAttributedText(current: AccountUsageBreakdown, hitText: String) -> NSAttributedString {
        let labelAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]
        let valueAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.labelColor,
        ]
        let separator = NSAttributedString(string: "  ·  ", attributes: labelAttrs)

        let segments: [(String, String)] = [
            (AppText.newInput, current.hasIncompleteBreakdown ? "--" : TokenAmountFormatter.compact(current.newInputTokens, maximumFractionDigits: 1)),
            (AppText.hit, current.hasIncompleteBreakdown ? "--" : "\(TokenAmountFormatter.compact(current.cachedInputTokens, maximumFractionDigits: 1)) (\(hitText))"),
            (AppText.output, current.hasIncompleteBreakdown ? "--" : TokenAmountFormatter.compact(current.outputTokens, maximumFractionDigits: 1)),
        ]

        let result = NSMutableAttributedString()
        for (index, segment) in segments.enumerated() {
            if index > 0 { result.append(separator) }
            result.append(NSAttributedString(string: "\(segment.0) ", attributes: labelAttrs))
            result.append(NSAttributedString(string: segment.1, attributes: valueAttrs))
        }
        return result
    }

    @objc private func refreshClicked() {
        onRefresh?()
    }

    // MARK: - NSTableViewDataSource & NSTableViewDelegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        if tableView === accountsTable {
            return accountTableRows.count
        }
        return sortedModels.count
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let rowView = HairlineTableRowView()
        let count = numberOfRows(in: tableView)
        rowView.drawsBottomHairline = row < count - 1
        return rowView
    }

    func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        guard tableView === modelsTable, let descriptor = tableView.sortDescriptors.first, let key = descriptor.key else {
            return
        }
        sortKey = key
        sortAscending = descriptor.ascending
        modelsTable.reloadData()
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isSyncingAccountSelection,
              let tableView = notification.object as? NSTableView,
              tableView === accountsTable else { return }
        let row = accountsTable.selectedRow
        let rows = accountTableRows
        guard rows.indices.contains(row) else { return }
        let targetID = rows[row].id
        guard targetID != selectedAccountID else { return }
        selectedAccountID = targetID
        applyReport()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let id = tableColumn?.identifier else { return nil }
        if tableView === accountsTable {
            let rows = accountTableRows
            guard rows.indices.contains(row) else { return nil }
            return makeAccountCell(tableView: tableView, columnID: id, account: rows[row])
        }
        let models = sortedModels
        guard models.indices.contains(row) else { return nil }
        return makeModelCell(tableView: tableView, columnID: id, model: models[row], accountTotalTokens: activeSelection.totalTokens)
    }

    private func makeAccountCell(
        tableView: NSTableView,
        columnID: NSUserInterfaceItemIdentifier,
        account: AccountUsageBreakdown
    ) -> NSView {
        let cell = reusableCell(tableView: tableView, identifier: columnID)
        let textField = cell.textField!
        textField.lineBreakMode = .byTruncatingTail
        switch columnID {
        case ColumnID.accountName:
            let suffix = account.isPrimary ? " (\(AppText.primaryAccountBadge))" : ""
            textField.stringValue = account.title + suffix
            textField.font = .systemFont(ofSize: 12, weight: (account.isAllAccounts || account.isPrimary) ? .semibold : .medium)
            textField.textColor = .labelColor
            textField.alignment = .left
            cell.toolTip = account.subtitle
        case ColumnID.accountTokens:
            let share: String
            if !account.isAllAccounts && report.all.totalTokens > 0 {
                let pct = Double(account.totalTokens) / Double(report.all.totalTokens) * 100
                share = String(format: " (%.0f%%)", pct)
            } else {
                share = ""
            }
            textField.stringValue = MenuDrawing.formatRawNumber(account.totalTokens) + share
            textField.font = .monospacedDigitSystemFont(ofSize: 12, weight: account.isAllAccounts ? .semibold : .medium)
            textField.textColor = .labelColor
            textField.alignment = .right
            cell.toolTip = "\(AppText.totalRequests): \(account.eventCount)"
        case ColumnID.accountCredits:
            textField.stringValue = Self.formatCredits(account.estimatedCredits, partial: account.isCreditsPartial, exemptAll: account.totalTokens > 0 && account.creditExemptTokens == account.totalTokens)
            textField.font = .monospacedDigitSystemFont(ofSize: 12, weight: account.isAllAccounts ? .semibold : .medium)
            textField.textColor = account.estimatedCredits == nil ? .secondaryLabelColor : .labelColor
            textField.alignment = .right
        case ColumnID.accountAPI:
            textField.stringValue = Self.formatAPI(account.estimatedCostUSD, partial: account.isAPIPartial, notApplicable: account.isAPINotApplicable)
            textField.font = .monospacedDigitSystemFont(ofSize: 12, weight: account.isAllAccounts ? .semibold : .medium)
            textField.textColor = account.estimatedCostUSD == nil ? .secondaryLabelColor : .labelColor
            textField.alignment = .right
        default:
            break
        }
        return cell
    }

    private func makeModelCell(
        tableView: NSTableView,
        columnID: NSUserInterfaceItemIdentifier,
        model: UsageModelBreakdown,
        accountTotalTokens: Int64
    ) -> NSView {
        let cell = reusableCell(tableView: tableView, identifier: columnID)
        let textField = cell.textField!
        textField.lineBreakMode = .byTruncatingTail

        let breakdownTip = [
            model.canonicalModel.map { $0 == model.model ? model.model : "\(model.model) → \($0)" } ?? model.model,
            "\(AppText.newInput): \(MenuDrawing.formatRawNumber(model.newInputTokens))",
            "\(AppText.hit): \(MenuDrawing.formatRawNumber(model.cachedInputTokens))",
            "\(AppText.output): \(MenuDrawing.formatRawNumber(model.outputTokens))",
        ].joined(separator: "\n")

        switch columnID {
        case ColumnID.modelName:
            var label = model.model
            if model.isFreeSafetyCheck {
                label += " · \(AppText.freeSafetyCheckTag)"
            } else if model.estimatedCostUSD == nil && model.estimatedCredits == nil {
                label += " · \(AppText.unpricedTag)"
            } else if model.isAPIPartial || model.isCreditsPartial {
                label += " · \(AppText.partialTag)"
            }
            textField.stringValue = label
            textField.font = .systemFont(ofSize: 12, weight: .medium)
            textField.textColor = .labelColor
            textField.alignment = .left
            cell.toolTip = breakdownTip
        case ColumnID.modelTokens:
            let share: String
            if accountTotalTokens > 0 {
                let pct = Double(model.totalTokens) / Double(accountTotalTokens) * 100
                share = String(format: " (%.0f%%)", pct)
            } else {
                share = ""
            }
            textField.stringValue = MenuDrawing.formatRawNumber(model.totalTokens) + share
            textField.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            textField.textColor = .labelColor
            textField.alignment = .right
            cell.toolTip = breakdownTip
        case ColumnID.modelCredits:
            textField.stringValue = Self.formatCredits(model.estimatedCredits, partial: model.isCreditsPartial, exemptAll: model.isFreeSafetyCheck)
            textField.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            textField.textColor = model.estimatedCredits == nil ? .secondaryLabelColor : .labelColor
            textField.alignment = .right
            cell.toolTip = breakdownTip
        case ColumnID.modelAPI:
            textField.stringValue = Self.formatAPI(model.estimatedCostUSD, partial: model.isAPIPartial, notApplicable: model.isAPINotApplicable)
            textField.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            textField.textColor = model.estimatedCostUSD == nil ? .secondaryLabelColor : .labelColor
            textField.alignment = .right
            cell.toolTip = breakdownTip
        default:
            break
        }
        return cell
    }

    private func reusableCell(tableView: NSTableView, identifier: NSUserInterfaceItemIdentifier) -> NSTableCellView {
        if let existing = tableView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView {
            return existing
        }
        let cell = NSTableCellView()
        cell.identifier = identifier
        let field = NSTextField(labelWithString: "")
        field.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(field)
        cell.textField = field
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
            field.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
            field.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    private static func formatCredits(_ value: Double?, partial: Bool, exemptAll: Bool) -> String {
        if exemptAll { return "0" }
        let base = CreditFormatter.string(value)
        return (partial && value != nil) ? "\(base)+" : base
    }

    private static func formatAPI(_ value: Double?, partial: Bool, notApplicable: Bool) -> String {
        if notApplicable { return "N/A" }
        let base = USDFormatter.string(value)
        return (partial && value != nil) ? "\(base)+" : base
    }

    override func layout() {
        super.layout()
        let margin: CGFloat = 20
        let contentWidth = bounds.width - margin * 2

        // Top toolbar
        titleLabel.frame = NSRect(x: margin, y: 16, width: 240, height: 22)
        dateLabel.frame = NSRect(x: margin, y: 38, width: 240, height: 16)
        let refreshWidth: CGFloat = 92
        refreshButton.frame = NSRect(x: bounds.width - margin - refreshWidth, y: 20, width: refreshWidth, height: 28)

        // 3 KPI summary cards
        let cardGap: CGFloat = 10
        let kpiWidth = floor((contentWidth - cardGap * 2) / 3)
        let kpiY: CGFloat = 64
        let kpiHeight: CGFloat = 76
        tokensCard.frame = NSRect(x: margin, y: kpiY, width: kpiWidth, height: kpiHeight)
        creditsCard.frame = NSRect(x: margin + kpiWidth + cardGap, y: kpiY, width: kpiWidth, height: kpiHeight)
        apiCard.frame = NSRect(x: margin + (kpiWidth + cardGap) * 2, y: kpiY, width: contentWidth - (kpiWidth + cardGap) * 2, height: kpiHeight)

        // Lightweight token composition summary strip
        tokenCompositionLabel.frame = NSRect(x: margin + 2, y: kpiY + kpiHeight + 8, width: contentWidth - 4, height: 18)

        var nextY = kpiY + kpiHeight + 36
        let footerHeight: CGFloat = 18
        let bottomLimit = bounds.height - margin - footerHeight - 8

        if shouldShowAccountsTable {
            accountsHeaderLabel.frame = NSRect(x: margin, y: nextY, width: 180, height: 18)
            accountsHintLabel.frame = NSRect(x: margin + 180, y: nextY + 1, width: contentWidth - 180, height: 16)
            nextY += 22
            let idealAccountsHeight = min(172, max(100, CGFloat(accountTableRows.count) * 30 + 44))
            let maxAccountsHeight = max(100, (bottomLimit - nextY - 40) * 0.44)
            let accountsHeight = min(idealAccountsHeight, maxAccountsHeight)
            accountsScroll.frame = NSRect(x: margin, y: nextY, width: contentWidth, height: accountsHeight)
            nextY += accountsHeight + 14
        }

        let headerWidth = floor(contentWidth * 0.58)
        modelsHeaderLabel.frame = NSRect(x: margin, y: nextY, width: headerWidth, height: 18)
        modelsScopeLabel.frame = NSRect(x: margin + headerWidth + 8, y: nextY + 1, width: contentWidth - headerWidth - 8, height: 16)
        nextY += 22

        let modelsHeight = max(110, bottomLimit - nextY)
        modelsScroll.frame = NSRect(x: margin, y: nextY, width: contentWidth, height: modelsHeight)
        emptyModelsLabel.frame = NSRect(x: margin + 16, y: nextY + modelsHeight / 2 - 10, width: contentWidth - 32, height: 20)

        footerLabel.frame = NSRect(x: margin, y: bounds.height - margin - footerHeight, width: contentWidth, height: footerHeight)
    }
}

@MainActor
private final class HairlineTableRowView: NSTableRowView {
    var drawsBottomHairline = true

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard drawsBottomHairline, !isSelected, !isNextRowSelected else { return }
        let line = NSRect(x: 12, y: bounds.height - 0.5, width: max(0, bounds.width - 24), height: 0.5)
        NSColor.separatorColor.withAlphaComponent(0.24).setFill()
        line.fill()
    }
}

@MainActor
private final class UsageSummaryMetricCard: PopoverCardView {
    private let accentBar = NSView()
    private let titleField = NSTextField(labelWithString: "")
    private let valueField = NSTextField(labelWithString: "--")
    private let subtitleField = NSTextField(labelWithString: "")

    init(title: String, accent: NSColor) {
        super.init(frame: .zero)
        accentBar.wantsLayer = true
        accentBar.layer?.backgroundColor = accent.withAlphaComponent(0.85).cgColor
        accentBar.layer?.cornerRadius = 1.5

        titleField.stringValue = title
        titleField.font = .systemFont(ofSize: 11, weight: .semibold)
        titleField.textColor = .secondaryLabelColor
        titleField.lineBreakMode = .byTruncatingTail

        valueField.font = .monospacedDigitSystemFont(ofSize: 22, weight: .bold)
        valueField.textColor = .labelColor
        valueField.lineBreakMode = .byTruncatingTail

        subtitleField.font = .systemFont(ofSize: 10.5)
        subtitleField.textColor = .secondaryLabelColor
        subtitleField.lineBreakMode = .byTruncatingTail

        for view in [accentBar, titleField, valueField, subtitleField] {
            addSubview(view)
        }
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var cardCornerRadius: CGFloat { 10 }

    func update(value: String, subtitle: String) {
        valueField.stringValue = value
        subtitleField.stringValue = subtitle
    }

    override func layout() {
        super.layout()
        accentBar.frame = NSRect(x: 4, y: 12, width: 3, height: bounds.height - 24)
        let textX: CGFloat = 14
        let textW = max(20, bounds.width - textX - 12)
        titleField.frame = NSRect(x: textX, y: 9, width: textW, height: 15)
        valueField.frame = NSRect(x: textX, y: 26, width: textW, height: 26)
        subtitleField.frame = NSRect(x: textX, y: 54, width: textW, height: 15)
    }
}
