import AppKit
import WorktreeKit

final class SettingsWorkspacesSection: SettingsSection, SettingsCountReporting {
    var landing: SettingsLanding { .workspaces }
    var rows: [SettingsRowDescription] { Self.rowDescriptions }
    static let rowDescriptions = [
        SettingsRowDescription(
            name: "Workspaces", description: "Folders with their own layout", group: "Workspaces",
            focusKey: "workspaces")
    ]
    private(set) var footer: ModalActionBar?
    var onExitToNav: (() -> Void)? { didSet { list.onExitToNav = onExitToNav } }
    var onCountChange: (() -> Void)?
    private var workspaceCount = 0
    private var hasLoadedWorkspaces = false
    var count: Int { workspaceCount }
    var countedNavTitle: String { hasLoadedWorkspaces ? "Workspaces (\(count))" : "Workspaces" }
    var onEditWorkspace: ((Workspace?) -> Void)?
    var onReorder: ((_ moved: Workspace, _ delta: Int, _ completion: @escaping (Bool) -> Void) -> Void)? {
        didSet {
            list.onReorder = { [weak self] row, delta, done in
                guard let self, let row = row as? WorkspaceRow else { return done(false) }
                let moved = row.workspace
                let generation = self.mountGeneration
                let hadFocus = KeyboardFocus.isFocused(row, in: self.list.rowsStack.window)
                self.onReorder?(moved, delta) { saved in
                    guard saved, generation == self.mountGeneration else { return done(false) }
                    ConfigLoader.loadWorkspaces { workspaces in
                        guard generation == self.mountGeneration else { return done(false) }
                        let shouldRestore = hadFocus && KeyboardFocus.isFocused(row, in: self.list.rowsStack.window)
                        self.populate(with: workspaces, focusing: shouldRestore ? moved.title : nil)
                        done(true)
                    }
                }
            }
        }
    }

    private let list = SettingsListController()
    private weak var reorderHint: NSTextField?
    private weak var openHint: NSView?
    private var mountGeneration = 0
    private var gitRefresh: GitRepoStatus.RefreshToken? { didSet { oldValue?.cancel() } }

    static var emptyHint: String {
        let chord = CommandCatalog.spec(for: .toggleRepoPicker).shortcut
        return "No workspaces yet. Add one to launch a folder with its own layout from "
            + (chord.isEmpty ? "the workspace picker." : "\(chord).")
    }

    func makeDetailView() -> NSView {
        let button = AppButton(title: "＋ Add Workspace", variant: .primary)
        button.isKeyboardFocusable = true
        button.onTap = { [weak self] in self?.onEditWorkspace?(nil) }
        list.addButton = button
        let hint = SettingsDetail.reorderHint()
        reorderHint = hint
        let open = SettingsDetail.openHint()
        openHint = open
        footer = ModalActionBar(leading: [open, hint], trailing: [button])
        populateRows()
        return list.makeDetailView()
    }

    func detailStops() -> [NSView] { list.detailStops() }
    func sectionWillHide() {
        mountGeneration += 1
        gitRefresh = nil
    }
    isolated deinit { gitRefresh?.cancel() }

    #if DEBUG
        var gitRefreshForTesting: GitRepoStatus.RefreshToken? { gitRefresh }
    #endif

    func reapplyTheme() { reorderHint?.textColor = Theme.current.chrome.ink(.faint) }

    private func populateRows() {
        mountGeneration += 1
        let generation = mountGeneration
        ConfigLoader.loadWorkspaces { [weak self] workspaces in
            guard let self, generation == self.mountGeneration else { return }
            self.populate(with: workspaces)
        }
        populate(with: nil)
    }

    private func populate(with workspaces: [Workspace]?, focusing title: String? = nil) {
        let focused = list.rows.first { KeyboardFocus.isFocused($0, in: list.rowsStack.window) }
        if let workspaces {
            workspaceCount = workspaces.count
            hasLoadedWorkspaces = true
        }
        onCountChange?()
        openHint?.isHidden = (workspaces?.isEmpty ?? true)
        reorderHint?.isHidden = (workspaces?.count ?? 0) < 2
        guard let workspaces else {
            list.replaceRows([], extras: [])
            return
        }
        if workspaces.isEmpty {
            list.replaceRows([], extras: [EmptyStateLabel(Self.emptyHint)])
        } else {
            let rows = workspaces.map { workspace -> WorkspaceRow in
                let row = WorkspaceRow(workspace: workspace)
                row.onChoose = { [weak self, weak row] in row.map { self?.onEditWorkspace?($0.workspace) } }
                return row
            }
            list.replaceRows(rows)
            gitRefresh = GitRepoStatus.refresh(workspaces.map(\.path), on: .thisMac) { [weak self] in
                for row in self?.list.rows.compactMap({ $0 as? WorkspaceRow }) ?? [] { row.applyGitStatus() }
            }
        }
        if let title,
            let moved = list.rows.compactMap({ $0 as? WorkspaceRow }).first(where: { $0.workspace.title == title })
        {
            moved.window?.makeFirstResponder(moved)
            KeyboardFocus.reveal(moved, among: list.detailStops())
        } else if focused != nil, let first = list.detailStops().first {
            list.rowsStack.window?.makeFirstResponder(first)
        }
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
                subtitleTruncation: .byTruncatingMiddle, subtitleFace: .mono,
                leading: .process(.workspace), trailing: .chevron),
            accessories: [badge])
        applyGitStatus()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
    override func reapplyTheme() {
        gitBadge.contentTintColor = Theme.current.chrome.ink(.faint)
        super.reapplyTheme()
    }
    func applyGitStatus() { gitBadge.isHidden = GitRepoStatus.known(workspace.path, on: .thisMac) != true }
}
