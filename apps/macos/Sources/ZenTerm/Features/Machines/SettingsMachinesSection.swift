import AppKit
import TerminalKit
import ZenTermCore

extension Notification.Name {
    static let machinesDidChange = Notification.Name("ZenTerm.machinesDidChange")
}

final class SettingsMachinesSection: EditingSettingsSection {
    // Where the section lands once it is on screen. A nil machine to edit is this Mac.
    enum Opening {
        case focus(String)
        case edit(String?)
    }

    var landing: SettingsLanding { .machines }
    var rows: [SettingsRowDescription] { Self.rowDescriptions }
    static let rowDescriptions = [
        SettingsRowDescription(
            name: "Machines", description: "Hosts that run panes and workspaces", group: "Machines",
            focusKey: "machines")
    ]
    private(set) var footer: ModalActionBar?
    var onExitToNav: (() -> Void)? { didSet { list.onExitToNav = onExitToNav } }
    var hasUnsavedChanges: Bool { editor?.hasUnsavedChanges ?? adding?.hasUnsavedChanges ?? local?.isEdited ?? false }
    weak var owner: SettingsOverlay?
    var isBusy: Bool { editor?.isBusy ?? adding?.isBusy ?? false }
    var editingMachineID: String? { editingOriginID }
    var onDetailChromeChange: (() -> Void)?
    var opening: Opening?
    private var adding: MachineSetupOverlay?
    private var local: MachineAppearanceFields?
    private var localStops: [NSView] {
        guard let local, let page else { return [] }
        return [page.back] + local.stops + localButtons
    }
    private var localButtons: [AppButton] = []
    private weak var localRow: SettingsFocusRow?

    private let cards: MachineCards.Host?
    private let machines: () -> [TerminalKit.Machine]
    private let order: SavedMachineOrder
    private let list = SettingsListController()
    private var shown: [TerminalKit.Machine] = []
    private var detailHost: NSView?
    private var editor: MachineFormOverlay?
    private(set) var page: SettingsEditorPage?
    private var editingOriginID: String?
    private var observer: NSObjectProtocol?
    private weak var reorderHint: NSTextField?
    private weak var openHint: NSView?
    private weak var emptyHint: NSTextField?

    init(
        cards: MachineCards.Host?, order: SavedMachineOrder = SavedMachineOrder(),
        machines: @escaping () -> [TerminalKit.Machine]
    ) {
        self.cards = cards
        self.order = order
        self.machines = machines
        guard cards != nil else { return }
        list.onReorder = { [weak self] row, delta, done in
            guard let self, let row = row as? MachineRow else { return done(false) }
            let saved = self.order.move(row.machineID, by: delta, among: self.machines())
            if saved { machinesChanged() }
            done(saved)
        }
    }

    isolated deinit { observer.map(NotificationCenter.default.removeObserver) }

    func makeDetailView() -> NSView {
        if let cards {
            let button = makeAddButton(cards)
            list.addButton = button
            let open = SettingsDetail.openHint()
            openHint = open
            let empty = SettingsDetail.emptyHint("Machines connect over SSH")
            emptyHint = empty
            let hint = SettingsDetail.reorderHint()
            reorderHint = hint
            footer = ModalActionBar(leading: [open, empty, hint], trailing: [button])
            empty.isHidden = true
        }
        observeMachines()
        populate()
        land()
        let host = NSView()
        host.translatesAutoresizingMaskIntoConstraints = false
        detailHost = host
        mount(list.makeDetailView(), in: host)
        return host
    }

    func detailStops() -> [NSView] {
        local == nil ? (editor?.stops ?? adding?.stops ?? list.detailStops()) : localStops
    }

    func openAddFromSearch() {
        guard let cards else { return }
        add(cards)
    }

    func sectionWillHide() {
        editor?.stopLogin()
        adding?.stopIfNeeded()
        adding = nil
        editor = nil
        page = nil
        editingOriginID = nil
        local = nil
        localButtons = []
        detailHost = nil
    }

    private func mount(_ view: NSView, in host: NSView) {
        for child in host.subviews { child.removeFromSuperview() }
        view.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            view.topAnchor.constraint(equalTo: host.topAnchor),
            view.bottomAnchor.constraint(equalTo: host.bottomAnchor),
        ])
    }

    func machinesChanged() {
        let listed = machines()
        guard Self.sameRows(listed, shown) else { return populate() }
        shown = listed
        for (row, machine) in zip(list.rows.compactMap({ $0 as? MachineRow }), listed) { row.setState(machine.state) }
    }

    private static func sameRows(_ one: [TerminalKit.Machine], _ other: [TerminalKit.Machine]) -> Bool {
        one.map { [$0.id, $0.name, $0.target] } == other.map { [$0.id, $0.name, $0.target] }
    }

    private func makeAddButton(_ cards: MachineCards.Host) -> AppButton {
        let button = AppButton(title: "＋ \(MachineAction.addName)", variant: .primary)
        button.isKeyboardFocusable = true
        button.onTap = { [weak self] in self?.add(cards) }
        return button
    }

    func reapplyTheme() {
        reorderHint?.textColor = Theme.current.chrome.ink(.faint)
        emptyHint?.textColor = Theme.current.chrome.ink(.muted)
        adding?.reapplyTheme()
        editor?.reapplyTheme()
    }

    private func land() {
        guard let opening else { return }
        self.opening = nil
        DispatchQueue.main.async { [weak self] in
            switch opening {
            case .focus(let id): self?.focus(id)
            case .edit(let id?): self?.edit(id)
            case .edit(nil): self?.editLocal()
            }
        }
    }

    private func observeMachines() {
        observer.map(NotificationCenter.default.removeObserver)
        observer = NotificationCenter.default.addObserver(forName: .machinesDidChange, object: nil, queue: .main) {
            [weak self] _ in
            MainActor.assumeIsolated { self?.machinesChanged() }
        }
    }

    private func populate() {
        let restore = list.rows.compactMap({ $0 as? MachineRow }).first {
            KeyboardFocus.isFocused($0, in: list.rowsStack.window)
        }?.machineID
        shown = machines()
        openHint?.isHidden = shown.isEmpty
        emptyHint?.isHidden = !shown.isEmpty
        reorderHint?.isHidden = shown.count < 2
        if shown.isEmpty {
            guard cards != nil else {
                list.replaceRows([], extras: [EmptyStateLabel("No machines yet.")])
                return
            }
            let empty = EmptyState(
                icon: .host,
                title: "Add your first machine",
                message: "Run agents on another machine over SSH. Its workspaces show up in the sidebar "
                    + "under its own name.")
            list.replaceRows([], extras: [empty])
        } else {
            let rows = shown.map { machine -> MachineRow in
                let row = MachineRow(machine, editable: cards != nil)
                row.onChoose = { [weak self] in self?.edit(machine.id) }
                return row
            }
            if cards != nil && GeneralConfig.current.machineTiles {
                let title = MachineAppearance.load(nil).title(SidebarSectionItem.thisMacName)
                let row = SettingsFocusRow(.init(title: title, subtitle: "This Mac", trailing: .chevron))
                row.onChoose = { [weak self] in self?.editLocal() }
                localRow = row
                list.replaceRows([row] + rows)
            } else {
                list.replaceRows(rows)
            }
        }
        if let restore { focus(restore) }
    }

    private func editLocal() {
        guard page == nil, let host = detailHost else { return }
        let page = makeEditorPage()
        let fields = MachineAppearanceFields(id: nil, name: SidebarSectionItem.thisMacName)
        let cancel = AppButton(title: "Cancel", variant: .secondary)
        let save = ModalShell.submitButton(title: "Save")
        cancel.onTap = { [weak self] in self?.finishEditing() }
        save.onTap = { [weak self] in
            self?.local?.save()
            self?.finishEditing()
        }
        let move: (NSView, Int) -> Void = { [weak self] view, delta in
            guard let self, let target = MachineFormOverlay.stop(after: view, by: delta, in: localStops) else { return }
            target.window?.makeFirstResponder(target)
            KeyboardFocus.reveal(target, among: localStops)
        }
        fields.wire(move: move, save: save.onTap)
        fields.display.onArrowLeft = { [weak page] in page?.exitToNav() }
        localButtons = [cancel, save]
        for button in [page.back, cancel, save] {
            button.isKeyboardFocusable = true
            button.onTab = { [weak button] in if let button { move(button, 1) } }
            button.onBacktab = { [weak button] in if let button { move(button, -1) } }
        }
        page.install(fields: fields.fields, footer: ModalActionBar(leading: [], trailing: localButtons))
        guard let body = page.body else { return }
        self.page = page
        local = fields
        mount(body, in: host)
        onDetailChromeChange?()
        fields.display.window?.makeFirstResponder(fields.display.field)
    }

    private func add(_ cards: MachineCards.Host) {
        guard page == nil, let host = detailHost else { return }
        let page = makeEditorPage()
        let setup = MachineSetupOverlay(actions: cards.actions, machines: cards.machines(), placement: .page(page)) {
            [weak self] in self?.finishEditing()
        }
        guard let body = page.body else { return }
        self.page = page
        adding = setup
        mount(body, in: host)
        onDetailChromeChange?()
        setup.focusInitialResponder()
    }

    private func edit(_ id: String) {
        guard let cards, let machine = shown.first(where: { $0.id == id }), let host = detailHost else { return }
        guard editor == nil else { return }
        let page = makeEditorPage()
        let editor = MachineFormOverlay(
            machine: machine, actions: cards.actions,
            lookUp: { id in cards.machines().first { $0.id == id } },
            logIn: { _ in },
            onDone: { [weak self] _ in self?.finishEditing() },
            onCancel: { [weak self] in self?.finishEditing() },
            onDismiss: { [weak self] in self?.finishEditing() }, page: page)
        guard let body = page.body else { return }
        self.page = page
        self.editor = editor
        editingOriginID = id
        mount(body, in: host)
        onDetailChromeChange?()
        editor.focusInitialResponder()
    }

    func cancelActiveStep() -> Bool {
        if editor?.isLoggingIn == true {
            editor?.cancelLogin()
            return true
        }
        guard let adding, adding.isActive else { return false }
        adding.cancel()
        return true
    }

    func finishEditing() {
        guard !isBusy else { return }
        let wasLocal = local != nil
        local = nil
        localButtons = []
        editor?.stopLogin()
        adding?.stopIfNeeded()
        adding = nil
        editor = nil
        page = nil
        guard let host = detailHost else { return }
        mount(list.makeDetailView(), in: host)
        populate()
        onDetailChromeChange?()
        if wasLocal, let localRow {
            localRow.window?.makeFirstResponder(localRow)
        } else if let editingOriginID {
            focus(editingOriginID)
            self.editingOriginID = nil
        } else if let button = list.addButton {
            button.window?.makeFirstResponder(button)
        }
    }

    private func focus(_ id: String) {
        guard
            let target = list.rows.compactMap({ $0 as? MachineRow }).first(where: { $0.machineID == id })
                ?? list.rows.first
        else {
            if let button = list.addButton { button.window?.makeFirstResponder(button) }
            return
        }
        list.rowsStack.window?.makeFirstResponder(target)
        KeyboardFocus.reveal(target, among: list.detailStops())
    }
}
