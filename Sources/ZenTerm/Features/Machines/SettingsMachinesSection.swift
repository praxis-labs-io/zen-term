import AppKit
import TerminalKit

extension Notification.Name {
    static let machinesDidChange = Notification.Name("ZenTerm.machinesDidChange")
}

final class SettingsMachinesSection: SettingsSection {
    var navTitle: String { "Machines" }
    var onExitToNav: (() -> Void)?
    var initialFocus: String?

    private let cards: MachineCards.Host?
    private let machines: () -> [TerminalKit.Machine]
    private var shown: [TerminalKit.Machine] = []
    private var observer: NSObjectProtocol?
    private var rows: [MachineRow] = []
    private var addButton: AppButton?
    private var rowsStack: NSStackView?
    private var fillSlide: RowFillSlide?

    // With no server to add or edit a machine, `cards` is nil: the rows still list, and Add Machine is not offered.
    init(cards: MachineCards.Host?, machines: @escaping () -> [TerminalKit.Machine]) {
        self.cards = cards
        self.machines = machines
    }

    isolated deinit {
        observer.map(NotificationCenter.default.removeObserver)
    }

    func makeDetailView() -> NSView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = ChromeMetrics.Spacing.s2
        stack.translatesAutoresizingMaskIntoConstraints = false
        rowsStack = stack
        fillSlide = RowFillSlide(host: stack)

        addButton = cards.map(makeAddButton)

        observeMachines()
        populate()
        focusInitialStop()
        return SettingsDetail.scroll(for: stack, outset: SettingsDetail.listOutset)
    }

    func detailStops() -> [NSView] { rows + [addButton].compactMap { $0 } }

    private func makeAddButton(_ cards: MachineCards.Host) -> AppButton {
        let button = AppButton(title: "＋ \(MachineAction.addName)", variant: .muted)
        button.isKeyboardFocusable = true
        button.onArrowUp = { [weak self, weak button] in self?.moveFocus(from: button, delta: -1) }
        button.onArrowLeft = { [weak self] in self?.onExitToNav?() }
        button.onTab = { [weak self, weak button] in self?.moveTab(from: button, delta: 1) }
        button.onBacktab = { [weak self, weak button] in self?.moveTab(from: button, delta: -1) }
        button.onTap = { cards.present(MachineCards.add(host: cards)) }
        return button
    }

    func machinesChanged() {
        let listed = machines()
        guard Self.sameRows(listed, shown) else { return populate() }
        shown = listed
        for (row, machine) in zip(rows, listed) { row.setState(machine.state) }
    }

    private static func sameRows(_ one: [TerminalKit.Machine], _ other: [TerminalKit.Machine]) -> Bool {
        one.map { [$0.id, $0.name, $0.target] } == other.map { [$0.id, $0.name, $0.target] }
    }

    private func focusInitialStop() {
        guard let initialFocus else { return }
        self.initialFocus = nil
        DispatchQueue.main.async { [weak self] in self?.focus(initialFocus) }
    }

    private func observeMachines() {
        observer.map(NotificationCenter.default.removeObserver)
        observer = NotificationCenter.default.addObserver(
            forName: .machinesDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.machinesChanged() }
        }
    }

    private func populate() {
        guard let stack = rowsStack else { return }
        let restore = focusedMachine()
        let addWasFocused = addButton.map { KeyboardFocus.isFocused($0, in: stack.window) } ?? false
        for arrangedSubview in stack.arrangedSubviews { arrangedSubview.removeFromSuperview() }
        rows = []

        let header = SettingsDetail.headerRow(caption: SectionCaption("Machines"), hint: nil)
        stack.addArrangedSubview(header)
        SettingsDetail.pinToListContent(header, in: stack)
        stack.setCustomSpacing(ChromeMetrics.Spacing.s10, after: header)

        shown = machines()
        if shown.isEmpty {
            let note = EmptyStateLabel(
                cards == nil
                    ? "No machines yet."
                    : "No machines yet. Add one to open workspaces and run panes on it from this Mac.")
            stack.addArrangedSubview(note)
            SettingsDetail.pinToListContent(note, in: stack)
        }
        for machine in shown {
            let row = makeRow(machine)
            rows.append(row)
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }

        if let addButton {
            let addRow = SettingsDetail.trailingRow(addButton)
            stack.addArrangedSubview(addRow)
            SettingsDetail.pinToListContent(addRow, in: stack)
            stack.setCustomSpacing(
                ChromeMetrics.Spacing.s16, after: stack.arrangedSubviews[stack.arrangedSubviews.count - 2])
            if addWasFocused { stack.window?.makeFirstResponder(addButton) }
        }
        restore.map(focus)
    }

    private func makeRow(_ machine: TerminalKit.Machine) -> MachineRow {
        let row = MachineRow(machine)
        let id = machine.id
        row.onChoose = { [weak self] in self?.edit(id) }
        row.onArrowUp = { [weak self, weak row] in self?.moveFocus(from: row, delta: -1) }
        row.onArrowDown = { [weak self, weak row] in self?.moveFocus(from: row, delta: 1) }
        row.onTab = { [weak self, weak row] in self?.moveTab(from: row, delta: 1) }
        row.onBacktab = { [weak self, weak row] in self?.moveTab(from: row, delta: -1) }
        row.onExitToNav = { [weak self] in self?.onExitToNav?() }
        fillSlide?.adopt(row)
        return row
    }

    private func edit(_ id: String) {
        guard let cards, let machine = shown.first(where: { $0.id == id }) else { return }
        cards.present(MachineCards.form(machine, host: cards))
    }

    private func focusedMachine() -> String? {
        let window = rowsStack?.window
        return rows.first { KeyboardFocus.isFocused($0, in: window) }?.machineID
    }

    private func focus(_ id: String) {
        guard let target = rows.first(where: { $0.machineID == id }) ?? rows.first else { return }
        rowsStack?.window?.makeFirstResponder(target)
        KeyboardFocus.reveal(target, among: detailStops())
    }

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
