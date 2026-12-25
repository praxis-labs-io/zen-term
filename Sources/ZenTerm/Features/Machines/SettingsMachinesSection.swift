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
    var initialFocus: String?

    private let cards: MachineCards.Host?
    private let machines: () -> [TerminalKit.Machine]
    private let list = SettingsListController()
    private var shown: [TerminalKit.Machine] = []
    private var observer: NSObjectProtocol?
    private weak var openHint: NSView?
    private weak var emptyHint: NSTextField?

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
            let empty = SettingsDetail.emptyHint("Machines connect over SSH")
            emptyHint = empty
            footer = ModalActionBar(leading: [open, empty], trailing: [button])
            empty.isHidden = true
        }
        observeMachines()
        populate()
        focusInitialStop()
        return list.makeDetailView()
    }

    func detailStops() -> [NSView] { list.detailStops() }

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

    func reapplyTheme() { emptyHint?.textColor = Theme.current.chrome.ink(.muted) }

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
        emptyHint?.isHidden = !shown.isEmpty
        if shown.isEmpty {
            guard cards != nil else {
                list.replaceRows([], extras: [EmptyStateLabel("No machines yet.")])
                return
            }
            let empty = SettingsEmptyState(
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
            list.replaceRows(rows)
        }
        if let restore { focus(restore) }
    }

    private func edit(_ id: String) {
        guard let cards, let machine = shown.first(where: { $0.id == id }) else { return }
        cards.present(MachineCards.form(machine, host: cards))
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
