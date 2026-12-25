import AppKit
import TerminalKit

extension Notification.Name {
    static let machinesDidChange = Notification.Name("ZenTerm.machinesDidChange")
}

final class SettingsMachinesSection: SettingsSection {
    var landing: SettingsLanding { .machines }
    var rows: [SettingsRowDescription] { Self.rowDescriptions }
    static let rowDescriptions = [
        SettingsRowDescription(
            name: "Machines", description: "Hosts that run panes and workspaces", group: "Machines",
            focusKey: "machines")
    ]
    private(set) var footer: ModalActionBar?
    var onExitToNav: (() -> Void)? { didSet { list.onExitToNav = onExitToNav } }
    var hasUnsavedChanges: Bool { editor?.hasUnsavedChanges ?? false }
    var detailTitle: String { editor == nil ? navTitle : "Edit Machine" }
    var detailHeaderView: NSView? { editor?.detailHeaderView }
    var detailFooter: ModalActionBar? { editor?.actionBar ?? footer }
    var isShowingOverlaidCard: Bool { editor?.isConfirmShowing ?? false }
    func handleEscape() -> Bool {
        guard let editor else { return false }
        editor.requestBack()
        return true
    }
    var protectsDraftOnNavigation: Bool { editor != nil }
    var isBusy: Bool { editor?.isBusy ?? false }
    var editingMachineID: String? { editor?.machineID }
    var onDetailChromeChange: (() -> Void)?
    var initialFocus: String?
    var initialDraftName: String?

    private let cards: MachineCards.Host?
    private let machines: () -> [TerminalKit.Machine]
    private let list = SettingsListController()
    private var shown: [TerminalKit.Machine] = []
    private var detailHost: NSView?
    private var editor: SettingsMachineEditor?
    private var editingOriginID: String?
    private var observer: NSObjectProtocol?
    private weak var openHint: NSView?

    init(cards: MachineCards.Host?, machines: @escaping () -> [TerminalKit.Machine]) {
        self.cards = cards
        self.machines = machines
    }

    isolated deinit { observer.map(NotificationCenter.default.removeObserver) }

    func makeDetailView() -> NSView {
        if let cards {
            let button = makeAddButton(cards)
            list.addButton = button
            let open = SettingsDetail.openHint()
            openHint = open
            footer = ModalActionBar(leading: [open], trailing: [button])
        }
        observeMachines()
        populate()
        let pendingEdit = initialDraftName.flatMap { draftName in
            initialFocus.map { (machineID: $0, draftName: draftName) }
        }
        if pendingEdit == nil { focusInitialStop() }
        let host = NSView()
        host.translatesAutoresizingMaskIntoConstraints = false
        detailHost = host
        mount(list.makeDetailView(), in: host)
        if let pendingEdit {
            initialFocus = nil
            initialDraftName = nil
            edit(pendingEdit.machineID, draftName: pendingEdit.draftName)
        }
        return host
    }

    func detailStops() -> [NSView] { editor?.detailStops ?? list.detailStops() }

    func sectionWillHide() {
        guard editor != nil else { return }
        finishEditing()
    }

    func sectionWillDismiss() {
        guard editor != nil else { return }
        finishEditing()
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
        button.onTap = { cards.present(MachineCards.add(host: cards)) }
        return button
    }

    private func focusInitialStop() {
        guard let initialFocus else { return }
        self.initialFocus = nil
        DispatchQueue.main.async { [weak self] in self?.focus(initialFocus) }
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
        if shown.isEmpty {
            let note = EmptyStateLabel(
                cards == nil
                    ? "No machines yet."
                    : "No machines yet. Add one to open workspaces and run panes on it from this Mac.")
            list.replaceRows([], extras: [note])
        } else {
            let rows = shown.map { machine -> MachineRow in
                let row = MachineRow(machine, editable: cards != nil)
                row.onChoose = { [weak self] in self?.edit(machine.id) }
                return row
            }
            list.replaceRows(rows)
        }
        if let restore { focus(restore) }
    }

    private func edit(_ id: String, draftName: String? = nil) {
        guard let cards, let machine = shown.first(where: { $0.id == id }), let host = detailHost else { return }
        guard editor == nil else { return }
        let editor = SettingsMachineEditor(
            machine: machine, actions: cards.actions,
            draftName: draftName,
            lookUp: { id in cards.machines().first { $0.id == id } },
            onLogIn: { machine, draftName in
                let setup = MachineCards.logIn(machine, draftName: draftName, host: cards)
                if let presentWithoutLeaving = cards.presentWithoutLeaving {
                    presentWithoutLeaving(setup)
                } else {
                    cards.present(setup)
                }
            },
            onSaved: { [weak self] in self?.finishEditing() },
            onRemoved: { [weak self] in self?.finishEditing() },
            onBack: { [weak self] in self?.finishEditing() })
        self.editor = editor
        editingOriginID = id
        footer = nil
        mount(editor, in: host)
        onDetailChromeChange?()
        DispatchQueue.main.async { editor.focusInitialResponder() }
    }

    private func finishEditing() {
        editor = nil
        guard let host = detailHost else { return }
        if let cards {
            let button = makeAddButton(cards)
            list.addButton = button
            let open = SettingsDetail.openHint()
            openHint = open
            footer = ModalActionBar(leading: [open], trailing: [button])
        }
        mount(list.makeDetailView(), in: host)
        populate()
        onDetailChromeChange?()
        if let editingOriginID {
            focus(editingOriginID)
            self.editingOriginID = nil
        } else {
            focusInitialStop()
        }
    }

    private func focus(_ id: String) {
        guard
            let target = list.rows.compactMap({ $0 as? MachineRow }).first(where: { $0.machineID == id })
                ?? list.rows.first
        else { return }
        list.rowsStack.window?.makeFirstResponder(target)
        KeyboardFocus.reveal(target, among: list.detailStops())
    }
}
