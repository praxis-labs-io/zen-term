import AppKit
import WorktreeKit
import ZenTermCore

final class SettingsWorkspacesSection: EditingSettingsSection {
    var landing: SettingsLanding { .workspaces }
    var rows: [SettingsRowDescription] { Self.rowDescriptions }
    static let rowDescriptions = [
        SettingsRowDescription(
            name: "Workspaces", description: "Folders with their own layout", group: "Workspaces",
            focusKey: "workspaces")
    ]
    private(set) var footer: ModalActionBar?
    var onExitToNav: (() -> Void)? { didSet { list.onExitToNav = onExitToNav } }
    var onDetailChromeChange: (() -> Void)?
    weak var owner: SettingsOverlay?
    var page: SettingsEditorPage? { editorPage }
    var hasUnsavedChanges: Bool { editor?.hasUnsavedChanges == true }
    var isBusy: Bool { editor?.isBusy == true }
    var blocksEditorInput: Bool { editor?.isBusy == true }
    private var editor: WorkspaceFormOverlay?
    private var editorPage: SettingsEditorPage?
    private weak var detailHost: NSView?
    private var editingTitle: String?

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
    private weak var emptyHint: NSTextField?
    private var mountGeneration = 0
    private var loadingWorkspaces = false
    private var pendingAddFromSearch = false
    private var shown: [Workspace] = []
    private var gitRefresh: GitRepoStatus.RefreshToken? { didSet { oldValue?.cancel() } }

    func makeDetailView() -> NSView {
        let button = AppButton(title: "＋ Add Workspace", variant: .primary)
        button.isKeyboardFocusable = true
        button.onTap = { [weak self] in self?.addWorkspace() }
        list.addButton = button
        let hint = SettingsDetail.reorderHint()
        reorderHint = hint
        let open = SettingsDetail.openHint()
        openHint = open
        let empty = SettingsDetail.emptyHint("Workspaces open folders with their own layout")
        emptyHint = empty
        footer = ModalActionBar(leading: [open, empty, hint], trailing: [button])
        empty.isHidden = true
        populateRows()
        let host = NSView()
        host.translatesAutoresizingMaskIntoConstraints = false
        detailHost = host
        mount(list.makeDetailView(), in: host)
        return host
    }

    func detailStops() -> [NSView] { editorPage == nil ? list.detailStops() : editorStops() }

    func openAddFromSearch() {
        if loadingWorkspaces {
            pendingAddFromSearch = true
        } else {
            addWorkspace()
        }
    }

    func sectionWillHide() {
        pendingAddFromSearch = false
        mountGeneration += 1
        gitRefresh = nil
        editor = nil
        editorPage = nil
        detailHost = nil
    }

    func owns(_ chord: KeyChord) -> Bool { editor?.owns(chord) == true }
    func handle(_ chord: KeyAction) -> Bool { editor?.handle(chord) == true }
    func performKeyEquivalent(with event: NSEvent) -> Bool {
        editor?.performKeyEquivalent(with: event) == true
    }
    func cancelActiveStep() -> Bool { editor?.cancelActiveStep() == true }

    private func finishEditing(focusing title: String? = nil, adding: Bool = false) {
        guard !isBusy else { return }
        editingTitle = nil
        editor = nil
        editorPage = nil
        guard let host = detailHost else { return }
        mount(list.makeDetailView(), in: host)
        populateRows(focusing: title, adding: adding)
        onDetailChromeChange?()
    }

    func finishEditing() { finishEditing(focusing: editingTitle, adding: editingTitle == nil) }

    private func mount(_ view: NSView, in host: NSView) {
        for subview in host.subviews { subview.removeFromSuperview() }
        view.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            view.topAnchor.constraint(equalTo: host.topAnchor),
            view.bottomAnchor.constraint(equalTo: host.bottomAnchor),
        ])
    }

    private func editorStops() -> [NSView] {
        [editorPage?.back, editor?.firstFocusStop].compactMap { $0 }
    }

    private func addWorkspace() { openEditor(nil) }

    private func edit(_ workspace: Workspace) { openEditor(workspace) }

    private func openEditor(_ workspace: Workspace?) {
        guard editor == nil, let host = detailHost else { return }
        let page = makeEditorPage()
        let originalTitle = workspace?.title
        let existingTitles = Set(shown.map(\.title)).subtracting(workspace.map { [$0.title] } ?? [])
        let form = WorkspaceFormOverlay(
            editing: workspace, existingTitles: existingTitles,
            onSubmit: { built, done in
                WorkspacePersistence.save(built, replacing: originalTitle, completion: done)
            },
            onSaved: { [weak self] built in self?.finishEditing(focusing: built.title) },
            onCancel: { [weak self] in self?.finishEditing(focusing: originalTitle, adding: originalTitle == nil) },
            onDismiss: { [weak self] in self?.finishEditing(focusing: originalTitle, adding: originalTitle == nil) },
            onDelete: workspace.map { existing in
                { done in WorkspacePersistence.delete(existing, completion: done) }
            },
            onDeleted: { [weak self] in self?.finishEditing(focusing: self?.nextFocusAfterDelete()) },
            onDeleteConfirmation: { [weak self] prompt, answer in self?.owner?.ask(prompt, then: answer) }, page: page)
        guard let body = page.body else { return }
        editor = form
        editorPage = page
        editingTitle = originalTitle
        mount(body, in: host)
        form.install(in: host.window)
        onDetailChromeChange?()
        form.focusInitialResponder()
    }

    static func nextFocusTitle(afterDeleting title: String, from workspaces: [Workspace]) -> String? {
        guard let index = workspaces.firstIndex(where: { $0.title == title }) else { return nil }
        let next = workspaces.indices.contains(index + 1) ? index + 1 : index - 1
        return workspaces.indices.contains(next) ? workspaces[next].title : nil
    }

    private func nextFocusAfterDelete() -> String? {
        guard let title = editingTitle else { return nil }
        return Self.nextFocusTitle(afterDeleting: title, from: shown)
    }

    private func focus(title: String) {
        let target =
            list.rows.compactMap { $0 as? WorkspaceRow }.first { $0.workspace.title == title } ?? list.rows.first
        guard let target else { return }
        target.window?.makeFirstResponder(target)
        KeyboardFocus.reveal(target, among: list.detailStops())
    }
    isolated deinit { gitRefresh?.cancel() }

    #if DEBUG
        var gitRefreshForTesting: GitRepoStatus.RefreshToken? { gitRefresh }
    #endif

    func reapplyTheme() {
        reorderHint?.textColor = Theme.current.chrome.ink(.faint)
        emptyHint?.textColor = Theme.current.chrome.ink(.muted)
    }

    private func populateRows(focusing title: String? = nil, adding: Bool = false) {
        mountGeneration += 1
        let generation = mountGeneration
        loadingWorkspaces = true
        ConfigLoader.loadWorkspaces { [weak self] workspaces in
            guard let self, generation == self.mountGeneration else { return }
            self.loadingWorkspaces = false
            let focusTitle = self.editor == nil ? title : nil
            self.populate(with: workspaces, focusing: focusTitle)
            if self.pendingAddFromSearch, self.editor == nil {
                self.pendingAddFromSearch = false
                self.addWorkspace()
            }
            if self.editor == nil, adding, let button = self.list.addButton {
                button.window?.makeFirstResponder(button)
            }
        }
        populate(with: nil)
    }

    private func populate(with workspaces: [Workspace]?, focusing title: String? = nil) {
        let focused = list.rows.first { KeyboardFocus.isFocused($0, in: list.rowsStack.window) }
        openHint?.isHidden = (workspaces?.isEmpty ?? true)
        emptyHint?.isHidden = !(workspaces?.isEmpty ?? false)
        reorderHint?.isHidden = (workspaces?.count ?? 0) < 2
        guard let workspaces else {
            shown = []
            list.replaceRows([], extras: [])
            return
        }
        shown = workspaces
        if workspaces.isEmpty {
            let empty = EmptyState(
                icon: .workspace,
                title: "Add your first workspace",
                message: "Add a folder with its own layout for quick access.")
            list.replaceRows([], extras: [empty])
        } else {
            let rows = workspaces.map { workspace -> WorkspaceRow in
                let row = WorkspaceRow(workspace: workspace)
                row.onChoose = { [weak self, weak row] in row.map { self?.edit($0.workspace) } }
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
                title: workspace.title, subtitle: HomeFolder.abbreviating(workspace.path.path),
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
