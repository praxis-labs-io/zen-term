import AppKit
import WorktreeKit

final class SettingsWorkspacesSection: SettingsSection {
    var navTitle: String { "Workspaces" }
    var onExitToNav: (() -> Void)?
    var onEditWorkspace: ((Workspace?) -> Void)?
    var onReorder: ((_ moved: Workspace, _ delta: Int, _ completion: @escaping (Bool) -> Void) -> Void)?

    private var isReordering = false

    private var rows: [WorkspaceRow] = []
    private var addButton: AppButton?
    private weak var reorderHint: NSTextField?
    private var rowsStack: NSStackView?
    private var fillSlide: RowFillSlide?
    private var gitRefresh: GitRepoStatus.RefreshToken? { didSet { oldValue?.cancel() } }

    static var emptyHint: String {
        let chord = CommandCatalog.spec(for: .toggleRepoPicker).shortcut
        return "No workspaces yet. Add one to launch a folder with its own layout from "
            + (chord.isEmpty ? "the workspace picker." : "\(chord).")
    }

    func makeDetailView() -> NSView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = ChromeMetrics.Spacing.s2
        stack.translatesAutoresizingMaskIntoConstraints = false
        rowsStack = stack
        fillSlide = RowFillSlide(host: stack)

        let button = AppButton(title: "＋ Add Workspace", variant: .muted)
        button.isKeyboardFocusable = true
        button.onArrowUp = { [weak self] in self?.moveFocus(from: self?.addButton, delta: -1) }
        button.onArrowLeft = { [weak self] in self?.onExitToNav?() }
        button.onTab = { [weak self] in self?.moveTab(from: self?.addButton, delta: 1) }
        button.onBacktab = { [weak self] in self?.moveTab(from: self?.addButton, delta: -1) }
        button.onTap = { [weak self] in self?.onEditWorkspace?(nil) }
        addButton = button

        populateRows()
        return SettingsDetail.scroll(for: stack, outset: SettingsDetail.listOutset)
    }

    func detailStops() -> [NSView] { rows + [addButton].compactMap { $0 } }

    func sectionWillHide() {
        mountGeneration += 1
        gitRefresh = nil
    }

    isolated deinit { gitRefresh?.cancel() }

    #if DEBUG
        var gitRefreshForTesting: GitRepoStatus.RefreshToken? { gitRefresh }
    #endif

    func reapplyTheme() {
        reorderHint?.textColor = Theme.current.chrome.ink(.faint)
    }

    private func populateRows() {
        populate(with: nil)
        mountGeneration += 1
        let generation = mountGeneration
        ConfigLoader.loadWorkspaces { [weak self] workspaces in
            guard let self, generation == self.mountGeneration else { return }
            self.populate(with: workspaces)
        }
    }

    /// Restores focus after the rebuild, which otherwise leaves the card's keyboard dead.
    private func populate(with workspaces: [Workspace]?, focusing title: String? = nil) {
        guard let stack = rowsStack, let addButton else { return }
        let focusedStop = stack.window?.firstResponder as? NSView
        let hadFocus = focusedStop.map { stop in detailStops().contains { $0 === stop } } ?? false
        let wasAddButton = focusedStop === addButton
        for arrangedSubview in stack.arrangedSubviews { arrangedSubview.removeFromSuperview() }
        rows = []

        let caption = SectionCaption("Workspaces")
        let reorderHintLabel = (workspaces?.count ?? 0) > 1 ? SettingsDetail.reorderHint() : nil
        reorderHint = reorderHintLabel
        let header = SettingsDetail.headerRow(caption: caption, hint: reorderHintLabel)
        stack.addArrangedSubview(header)
        SettingsDetail.pinToListContent(header, in: stack)

        if let workspaces, workspaces.isEmpty {
            let hint = EmptyStateLabel(Self.emptyHint)
            stack.addArrangedSubview(hint)
            SettingsDetail.pinToListContent(hint, in: stack)
        } else if let workspaces {
            for workspace in workspaces {
                let row = WorkspaceRow(workspace: workspace)
                row.onChoose = { [weak self, weak row] in row.map { self?.onEditWorkspace?($0.workspace) } }
                row.onArrowUp = { [weak self, weak row] in self?.moveFocus(from: row, delta: -1) }
                row.onArrowDown = { [weak self, weak row] in self?.moveFocus(from: row, delta: 1) }
                row.onMoveUp = { [weak self, weak row] in self?.move(row, delta: -1) }
                row.onMoveDown = { [weak self, weak row] in self?.move(row, delta: 1) }
                row.onTab = { [weak self, weak row] in self?.moveTab(from: row, delta: 1) }
                row.onBacktab = { [weak self, weak row] in self?.moveTab(from: row, delta: -1) }
                row.onExitToNav = { [weak self] in self?.onExitToNav?() }
                rows.append(row)
                stack.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
                fillSlide?.adopt(row)
            }
            gitRefresh = GitRepoStatus.refresh(workspaces.map(\.path), on: .thisMac) { [weak self] in
                for row in self?.rows ?? [] { row.applyGitStatus() }
            }
        }
        stack.setCustomSpacing(ChromeMetrics.Spacing.s10, after: header)

        let addRow = SettingsDetail.trailingRow(addButton)
        stack.addArrangedSubview(addRow)
        SettingsDetail.pinToListContent(addRow, in: stack)
        stack.setCustomSpacing(
            ChromeMetrics.Spacing.s16, after: stack.arrangedSubviews[stack.arrangedSubviews.count - 2])

        if let title, let moved = rows.first(where: { $0.workspace.title == title }) {
            stack.window?.makeFirstResponder(moved)
            KeyboardFocus.reveal(moved, among: detailStops())
            return
        }
        if hadFocus { stack.window?.makeFirstResponder(wasAddButton ? addButton : detailStops().first) }
    }

    private func move(_ row: WorkspaceRow?, delta: Int) {
        guard !isReordering, let row, let onReorder else { return }
        let generation = mountGeneration
        let moved = row.workspace
        isReordering = true
        onReorder(moved, delta) { [weak self, weak row] saved in
            guard let self else { return }
            guard saved, generation == self.mountGeneration else {
                self.isReordering = false
                return
            }
            ConfigLoader.loadWorkspaces { [weak self, weak row] workspaces in
                guard let self else { return }
                self.isReordering = false
                guard generation == self.mountGeneration else { return }
                let focused = self.rowsStack?.window?.firstResponder
                self.populate(with: workspaces, focusing: focused === row ? moved.title : nil)
            }
        }
    }

    private var mountGeneration = 0

    private func moveFocus(from view: NSView?, delta: Int) {
        guard let view else { return }
        let stops = detailStops()
        guard let anchor = stops.firstIndex(where: { $0 === view }) else { return }
        SettingsDetail.moveFocus(stops: stops, from: anchor, delta: delta, holding: fillSlide) { $0 }
    }

    private func moveTab(from view: NSView?, delta: Int) {
        guard let view else { return }
        let stops = detailStops()
        guard let anchor = stops.firstIndex(where: { $0 === view }) else { return }
        if delta < 0, anchor == 0 {
            onExitToNav?()
            return
        }
        SettingsDetail.moveFocus(stops: stops, from: anchor, delta: delta, wrap: true, holding: fillSlide) { $0 }
    }
}

final class WorkspaceRow: SettingsFocusRow {
    let workspace: Workspace
    private let gitBadge: NSImageView

    init(workspace: Workspace) {
        self.workspace = workspace
        let badge = NSImageView()
        badge.image = IconCatalog.gitBadge()
        badge.setAccessibilityLabel("Git repository")
        badge.contentTintColor = Theme.current.chrome.ink(.faint)
        badge.setContentHuggingPriority(.required, for: .horizontal)
        gitBadge = badge
        super.init(
            Content(
                title: workspace.title, subtitle: PathDisplay.abbreviatingHome(workspace.path.path),
                subtitleTruncation: .byTruncatingMiddle),
            accessories: [badge])
        applyGitStatus()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func reapplyTheme() {
        gitBadge.contentTintColor = Theme.current.chrome.ink(.faint)
        super.reapplyTheme()
    }

    func applyGitStatus() {
        gitBadge.isHidden = GitRepoStatus.known(workspace.path, on: .thisMac) != true
    }
}
