import AppKit

final class MovePickerOverlay: PaletteOverlay {
    enum Row: Equatable {
        case header(String)
        case destination(MoveDestinations.Row)
    }

    static let returnTitle = "Move"

    private let sections: [MoveDestinations.Section]
    private let onChoose: (MoveDestinations.Target) -> Void
    private let noneText: String
    private(set) var rows: [Row] = []

    init(
        sections: [MoveDestinations.Section], noneText: String,
        onChoose: @escaping (MoveDestinations.Target) -> Void, onDismiss: @escaping () -> Void
    ) {
        self.sections = sections
        self.noneText = noneText
        self.onChoose = onChoose
        super.init(placeholder: "Search destinations", emptyText: "No matching destinations", onDismiss: onDismiss)
        applyFilter(query: "")
        refreshRows()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    static func leading(_ target: MoveDestinations.Target) -> ListRow.Leading {
        switch target {
        case .pane(.drawer(let edge, _)): .process(.place(MoveDestinations.title(of: edge), symbol: edge.symbol))
        case .pane(.scratch): .process(.place(MoveDestinations.scratchTitle, symbol: ToolFloat.scratch.icon))
        case .pane(.float):
            .process(.place(MoveDestinations.floatTitle, symbol: PaneHeader.Control.floatSymbol))
        case .pane: .process(.tab)
        case .workspace: .process(.workspace)
        }
    }

    override func numberOfRows() -> Int { rows.count }

    override func makeRow(at index: Int) -> PaletteRowView {
        switch rows[index] {
        case .header(let title): return PaletteSectionHeader(title: title)
        case .destination(let destination):
            let row = SelectableRowView(
                ListRow.Content(title: destination.title, leading: Self.leading(destination.target)))
            row.detail = destination.detail
            return row
        }
    }

    override func isSelectable(at index: Int) -> Bool {
        if case .destination = rows[index] { return true }
        return false
    }

    override func returnAction(at index: Int) -> String? { Self.returnTitle }

    override func emptyText(for query: String) -> String {
        sections.isEmpty ? noneText : super.emptyText(for: query)
    }

    override func applyFilter(query: String) {
        rows = MoveDestinations.matching(query, in: sections).flatMap { section in
            [Row.header(section.title)] + section.rows.map(Row.destination)
        }
    }

    override func activate(index: Int, modifiers: NSEvent.ModifierFlags) {
        guard rows.indices.contains(index), case .destination(let destination) = rows[index] else { return }
        onChoose(destination.target)
    }
}
