import AppKit

// Keeps a machine's row across refreshes, so a change to one never takes the keyboard from another.
final class MachineStepList: NSView {
    private let stack = NSStackView()
    private var shown: [[String]] = []
    private(set) var rows: [MachineStepRow] = []
    var onRemove: ((String) -> Void)?
    var onAct: ((MachineStepEntry) -> Void)?

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = ChromeMetrics.Spacing.s6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show(_ sections: [MachineStepSection]) {
        let arrangement = sections.map { [$0.caption] + $0.entries.map(\.id) }
        guard arrangement != shown else {
            for (row, entry) in zip(rows, sections.flatMap(\.entries)) { row.show(entry) }
            return
        }
        shown = arrangement
        arrange(sections)
    }

    private func arrange(_ sections: [MachineStepSection]) {
        let focused = rows.first { KeyboardFocus.isFocused($0, in: window) }
        var kept = Dictionary(rows.map { ($0.entry.id, $0) }) { first, _ in first }
        rows = []
        for view in stack.arrangedSubviews { view.removeFromSuperview() }
        for section in sections {
            if let last = stack.arrangedSubviews.last {
                stack.setCustomSpacing(ChromeMetrics.Spacing.s20, after: last)
            }
            place(SectionCaption(section.caption))
            for entry in section.entries {
                let row = kept.removeValue(forKey: entry.id) ?? makeRow(entry)
                row.show(entry)
                rows.append(row)
                place(row)
                stack.setCustomSpacing(NSStackView.useDefaultSpacing, after: row)
            }
        }
        if let focused, rows.contains(focused), focused.acceptsFirstResponder { window?.makeFirstResponder(focused) }
    }

    private func place(_ view: NSView) {
        stack.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    private func makeRow(_ entry: MachineStepEntry) -> MachineStepRow {
        let row = MachineStepRow(entry)
        row.onRemove = { [weak self] in self?.onRemove?($0) }
        row.onAct = { [weak self] in self?.onAct?($0) }
        row.onArrowUp = { [weak self, weak row] in self?.moveFocus(from: row, by: -1) }
        row.onArrowDown = { [weak self, weak row] in self?.moveFocus(from: row, by: 1) }
        return row
    }

    // A row with nothing to do takes no focus, so the keyboard passes over it.
    private func moveFocus(from row: MachineStepRow?, by delta: Int) {
        let stops = rows.filter { $0 === row || $0.acceptsFirstResponder }
        guard let next = KeyboardFocus.step(from: stops.firstIndex { $0 === row }, delta: delta, count: stops.count)
        else { return }
        window?.makeFirstResponder(stops[next])
    }
}
