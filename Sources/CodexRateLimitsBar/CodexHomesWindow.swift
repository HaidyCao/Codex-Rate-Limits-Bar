import AppKit
import CodexRateLimitsCore

@MainActor
final class CodexHomesWindow: NSWindowController {
    let selectionView: CodexHomesView

    init(selection: CodexHomeSelection, onApply: @escaping (CodexHomeSelection) throws -> Void) {
        selectionView = CodexHomesView(selection: selection)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 660, height: 500),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = AppText.codexHomes
        window.minSize = NSSize(width: 660, height: 450)
        window.contentView = selectionView
        window.isReleasedWhenClosed = false
        super.init(window: window)
        selectionView.onApply = { [weak self] value in try onApply(value); self?.close() }
        selectionView.onCancel = { [weak self] in self?.close() }
        window.center()
    }

    required init?(coder: NSCoder) { nil }
}

@MainActor
final class CodexHomesView: NSView {
    var onApply: ((CodexHomeSelection) throws -> Void)?
    var onCancel: (() -> Void)?
    private let home: URL
    private var candidates: [CodexHomeCandidate] = []
    private var selectedPaths: Set<String>
    private var excludedPaths: Set<String>
    private var activePath: String
    private let accountLabel = NSTextField(labelWithString: AppText.officialAccountFolder)
    let accountPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let scope = NSTextField(wrappingLabelWithString: AppText.codexHomeScope)
    private let foldersLabel = NSTextField(labelWithString: AppText.localUsageFolders)
    private let scroll = NSScrollView()
    private let rows = CodexHomeRowsView()
    private var checkboxes: [NSButton] = []
    private var detailLabels: [NSTextField] = []
    private var removeButtons: [NSButton?] = []
    private let errorLabel = NSTextField(wrappingLabelWithString: "")
    private let rescan = NSButton(title: AppText.rescanFolders, target: nil, action: nil)
    private let add = NSButton(title: AppText.addCodexFolder, target: nil, action: nil)
    private let restoreRemoved = NSButton(title: "", target: nil, action: nil)
    private let apply = NSButton(title: AppText.applyCodexFolders, target: nil, action: nil)
    private let cancel = NSButton(title: AppText.cancelFolderSelection, target: nil, action: nil)

    init(selection: CodexHomeSelection, home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.home = home
        selectedPaths = Set(selection.localHomes)
        excludedPaths = Set(selection.excludedHomes)
        activePath = selection.activeHome
        super.init(frame: NSRect(x: 0, y: 0, width: 660, height: 500))
        accountLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        foldersLabel.font = accountLabel.font
        scope.font = .systemFont(ofSize: 12)
        scope.textColor = .secondaryLabelColor
        errorLabel.textColor = .systemRed
        accountPopup.target = self
        accountPopup.action = #selector(accountChanged)
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.documentView = rows
        for view in [accountLabel, accountPopup, scope, foldersLabel, scroll, errorLabel, rescan, add, restoreRemoved, cancel, apply] {
            addSubview(view)
        }
        for (button, action) in [(rescan, #selector(rescanFolders)), (add, #selector(addFolder)),
                                 (restoreRemoved, #selector(restoreRemovedFolders)),
                                 (cancel, #selector(cancelSelection)), (apply, #selector(applySelection))] {
            button.bezelStyle = .rounded
            button.target = self
            button.action = action
        }
        apply.keyEquivalent = "\r"
        cancel.keyEquivalent = "\u{1b}"
        reloadCandidates()
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }

    var selection: CodexHomeSelection {
        CodexHomeSelection(
            activeHome: URL(fileURLWithPath: activePath),
            localHomes: selectedPaths.map { URL(fileURLWithPath: $0) },
            excludedHomes: excludedPaths.map { URL(fileURLWithPath: $0) }
        )
    }
    var candidateCount: Int { candidates.count }
    var checkedPaths: Set<String> { selectedPaths }
    var removedPaths: Set<String> { excludedPaths }

    func reloadCandidates() {
        candidates = CodexHomeDiscovery.discover(
            home: home,
            including: Array(selectedPaths) + [activePath],
            excluding: Array(excludedPaths)
        )
        accountPopup.removeAllItems()
        for candidate in candidates {
            accountPopup.addItem(withTitle: candidate.displayPath(home: home))
            accountPopup.lastItem?.representedObject = candidate.path
            accountPopup.lastItem?.isEnabled = candidate.isAvailable
        }
        accountPopup.selectItem(at: candidates.firstIndex { $0.path == activePath } ?? 0)
        accountPopup.toolTip = activePath
        rows.subviews.forEach { $0.removeFromSuperview() }
        checkboxes = []
        detailLabels = []
        removeButtons = []
        for (index, candidate) in candidates.enumerated() {
            let check = NSButton(checkboxWithTitle: candidate.displayPath(home: home), target: self, action: #selector(localChanged(_:)))
            check.tag = index
            check.state = selectedPaths.contains(candidate.path) ? .on : .off
            check.isEnabled = candidate.path != activePath
            check.toolTip = candidate.path
            let detail = NSTextField(labelWithString: AppText.codexFolderEvidence(candidate))
            detail.font = .systemFont(ofSize: 11)
            detail.textColor = .secondaryLabelColor
            detail.tag = index
            rows.addSubview(check)
            rows.addSubview(detail)
            checkboxes.append(check)
            detailLabels.append(detail)

            if candidate.path != activePath {
                let remove = NSButton(title: AppText.removeCodexFolder, target: self, action: #selector(removeFolder(_:)))
                remove.bezelStyle = .rounded
                remove.controlSize = .small
                remove.font = .systemFont(ofSize: 11)
                remove.tag = index
                remove.toolTip = AppText.removeCodexFolderTooltip
                rows.addSubview(remove)
                removeButtons.append(remove)
            } else {
                removeButtons.append(nil)
            }
        }
        restoreRemoved.isHidden = excludedPaths.isEmpty
        if !excludedPaths.isEmpty {
            restoreRemoved.title = AppText.restoreRemovedFolders(count: excludedPaths.count)
        }
        errorLabel.stringValue = candidates.first { $0.path == activePath }?.isAvailable == true ? "" : AppText.folderUnavailable
        errorLabel.toolTip = nil
        scroll.contentView.scroll(to: .zero)
        needsLayout = true
    }

    func removeCandidate(path: String) {
        let canonical = CodexHomeDiscovery.candidate(URL(fileURLWithPath: path)).path
        guard canonical != activePath else { return }
        selectedPaths.remove(canonical)
        if CodexHomeDiscovery.autoDiscoveredPaths(home: home).contains(canonical) {
            excludedPaths.insert(canonical)
        }
        reloadCandidates()
    }

    @objc func restoreRemovedFolders() {
        excludedPaths.removeAll()
        reloadCandidates()
    }

    @objc private func accountChanged() {
        guard let path = accountPopup.selectedItem?.representedObject as? String else { return }
        activePath = path
        selectedPaths.insert(path)
        excludedPaths.remove(path)
        reloadCandidates()
    }

    @objc private func localChanged(_ sender: NSButton) {
        let path = candidates[sender.tag].path
        if sender.state == .on {
            selectedPaths.insert(path)
            excludedPaths.remove(path)
        } else {
            selectedPaths.remove(path)
        }
    }

    @objc private func removeFolder(_ sender: NSButton) {
        guard candidates.indices.contains(sender.tag) else { return }
        removeCandidate(path: candidates[sender.tag].path)
    }

    @objc private func rescanFolders() { reloadCandidates() }
    @objc private func cancelSelection() { onCancel?() }
    @objc private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.showsHiddenFiles = true
        panel.directoryURL = home
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let candidate = CodexHomeDiscovery.candidate(url)
        guard candidate.isAvailable && (candidate.hasAuthentication || candidate.hasConfiguration || candidate.hasSessions) else {
            errorLabel.stringValue = AppText.folderSelectionError
            return
        }
        excludedPaths.remove(candidate.path)
        selectedPaths.insert(candidate.path)
        reloadCandidates()
    }

    @objc func applySelection() {
        let candidate = CodexHomeDiscovery.candidate(URL(fileURLWithPath: activePath))
        guard candidate.isAvailable else { errorLabel.stringValue = AppText.folderSelectionError; return }
        do { try onApply?(selection) }
        catch {
            errorLabel.stringValue = AppText.folderApplyError
            errorLabel.toolTip = error.localizedDescription
        }
    }

    override func layout() {
        super.layout()
        let width = bounds.width - 48
        accountLabel.frame = NSRect(x: 24, y: 24, width: width, height: 20)
        accountPopup.frame = NSRect(x: 22, y: 50, width: width + 4, height: 28)
        scope.frame = NSRect(x: 24, y: 88, width: width, height: 44)
        foldersLabel.frame = NSRect(x: 24, y: 144, width: width, height: 20)
        scroll.frame = NSRect(x: 24, y: 172, width: width, height: bounds.height - 276)
        rows.frame = NSRect(x: 0, y: 0, width: width - 20, height: max(scroll.contentSize.height, CGFloat(candidates.count) * 56 + 8))
        let removeWidth: CGFloat = 72
        for (index, check) in checkboxes.enumerated() {
            let y = CGFloat(index) * 56 + 8
            let hasRemove = removeButtons.indices.contains(index) && removeButtons[index] != nil
            let rightInset: CGFloat = hasRemove ? removeWidth + 20 : 24
            check.frame = NSRect(x: 12, y: y, width: rows.bounds.width - rightInset, height: 24)
            if detailLabels.indices.contains(index) {
                detailLabels[index].frame = NSRect(x: 32, y: y + 27, width: rows.bounds.width - rightInset - 20, height: 17)
            }
            if hasRemove, let button = removeButtons[index] {
                button.frame = NSRect(x: rows.bounds.width - removeWidth - 10, y: y + 12, width: removeWidth, height: 22)
            }
        }
        errorLabel.frame = NSRect(x: 24, y: bounds.height - 95, width: width, height: 25)
        rescan.frame = NSRect(x: 24, y: bounds.height - 54, width: 92, height: 30)
        add.frame = NSRect(x: 122, y: bounds.height - 54, width: 114, height: 30)
        restoreRemoved.frame = NSRect(x: 242, y: bounds.height - 54, width: 152, height: 30)
        cancel.frame = NSRect(x: bounds.width - 252, y: bounds.height - 54, width: 84, height: 30)
        apply.frame = NSRect(x: bounds.width - 162, y: bounds.height - 54, width: 138, height: 30)
    }
}

@MainActor
private final class CodexHomeRowsView: NSView {
    override var isFlipped: Bool { true }
}
