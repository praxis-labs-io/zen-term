import AppKit
import TerminalKit

// The sidebar's own sections and rows over fixture data. One keyboard stop, whose arrows walk the rows.
final class SampleSidebar: NSView {
    enum Row {
        case workspace(id: Int, name: String)
        case agent(SidebarAgentItem)

        var id: Int {
            switch self {
            case .workspace(let id, _): id
            case .agent(let item): item.id.raw
            }
        }
    }

    struct Machine {
        let name: String
        let rows: [Row]
    }

    enum Rows {
        case machines([Machine])
        case plain([Row])
    }

    struct Section {
        let title: String
        let rows: Rows
    }

    var selection: Int { didSet { if selection != oldValue { showSelection() } } }
    var onSelect: ((Int) -> Void)?
    var onFocusChange: ((Bool) -> Void)?

    private var rows: [(id: Int, view: ListRow)] = []
    private var cursor: Int?
    private lazy var fillSlide = RowFillSlide(host: self)

    init(_ sections: [Section], selection: Int) {
        self.selection = selection
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        var above: NSLayoutYAxisAnchor?
        for section in sections {
            let gap = above == nil ? 0 : ChromeMetrics.Spacing.s24
            switch section.rows {
            case .plain(let rows):
                above = add(rows, titled: section.title, machine: nil, below: above ?? topAnchor, gap: gap)
            case .machines(let machines):
                let caption = SectionCaption(section.title)
                caption.ink = .subtle
                caption.translatesAutoresizingMaskIntoConstraints = false
                addSubview(caption)
                NSLayoutConstraint.activate([
                    caption.leadingAnchor.constraint(equalTo: leadingAnchor, constant: SidebarView.captionLeading),
                    caption.centerYAnchor.constraint(
                        equalTo: above ?? topAnchor, constant: gap + SidebarView.captionHeight / 2),
                ])
                for (index, machine) in machines.enumerated() {
                    above = add(
                        machine.rows, titled: machine.name, machine: machine.name, below: above ?? topAnchor,
                        gap: index == 0 ? gap + SidebarView.nestedSectionsTop : ChromeMetrics.Spacing.s4)
                }
            }
        }
        above.map { bottomAnchor.constraint(greaterThanOrEqualTo: $0) }?.isActive = true
        let snug = above.map { bottomAnchor.constraint(equalTo: $0) }
        snug?.priority = .fittingSizeCompression
        snug?.isActive = true
        setAccessibilityElement(true)
        setAccessibilityRole(.list)
        setAccessibilityLabel(sections.map(\.title).joined(separator: ", "))
        showSelection()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }

    func target(_ id: Int) -> NSView? {
        let row = rows.first { $0.id == id }?.view
        return row?.leadingGlyph ?? row
    }

    func update(_ item: SidebarAgentItem) {
        (rows.first { $0.id == item.id.raw }?.view as? SidebarAgentRow)?.render(item)
    }

    private func add(
        _ items: [Row], titled title: String, machine: String?, below above: NSLayoutYAxisAnchor, gap: CGFloat
    ) -> NSLayoutYAxisAnchor {
        let section = SidebarMachineSection(machine: machine, addButton: nil)
        section.isSubheading = machine != nil
        addSubview(section)
        NSLayoutConstraint.activate([
            section.topAnchor.constraint(equalTo: above, constant: gap),
            section.leadingAnchor.constraint(equalTo: leadingAnchor),
            section.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        for item in items {
            let row = view(for: item)
            section.rowStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: section.rowStack.widthAnchor).isActive = true
            fillSlide.adopt(row)
            rows.append((item.id, row))
        }
        section.apply(
            SidebarSectionItem(
                machine: machine, title: title, foldKey: nil, isFolded: false, state: nil, addsWorkspace: false,
                notice: nil, action: nil, rows: []))
        return section.bottomAnchor
    }

    private func view(for row: Row) -> ListRow {
        switch row {
        case .workspace(let id, let name):
            return NavRow(title: name, variant: .leading(.workspace), focusesOnClick: false) { [weak self] in
                self?.onSelect?(id)
            }
        case .agent(let item):
            let row = SidebarAgentRow { [weak self] in self?.onSelect?(item.id.raw) }
            row.render(item)
            return row
        }
    }

    private func showSelection() {
        for (id, view) in rows {
            if let agent = view as? SidebarAgentRow {
                agent.isShown = id == selection
            } else {
                view.isCurrent = id == selection
            }
            view.setAccessibilitySelected(id == selection)
        }
        setAccessibilityValue(rows.first { $0.id == selection }?.view.content.title)
        if cursor != nil { moveCursor(to: selectedIndex) }
    }

    private var selectedIndex: Int? { rows.firstIndex { $0.id == selection } }

    private func moveCursor(to index: Int?) {
        guard index != cursor else { return }
        if let cursor { rows[cursor].view.setKeyboardFocus(false) }
        cursor = index
        if let index { rows[index].view.setKeyboardFocus(true) }
    }

    // A click selects without taking the keyboard, or the example would stay paused after the pointer leaves.
    override var acceptsFirstResponder: Bool { NSApp.currentEvent?.type != .leftMouseDown }

    override func becomeFirstResponder() -> Bool {
        moveCursor(to: selectedIndex ?? 0)
        onFocusChange?(true)
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        moveCursor(to: nil)
        onFocusChange?(false)
        return super.resignFirstResponder()
    }

    override func keyDown(with event: NSEvent) {
        switch KeyboardFocus.key(for: event) {
        case .up: moveCursor(to: KeyboardFocus.step(from: cursor, delta: -1, count: rows.count) ?? cursor)
        case .down: moveCursor(to: KeyboardFocus.step(from: cursor, delta: 1, count: rows.count) ?? cursor)
        case .activate where KeyboardFocus.isUnmodified(event):
            if let cursor, !event.isARepeat { onSelect?(rows[cursor].id) }
        default: super.keyDown(with: event)
        }
    }
}
