// Where lazygit's panels sit on a terminal of this many cells. It drops the panels that do not fit, as lazygit does, and
// stacks the files over the diff when it is narrow.
struct LazygitGrid: Equatable {
    enum Panel { case status, files, branches, commits, diff }

    struct Cells: Equatable {
        var column: Int
        var row: Int
        var columns: Int
        var rows: Int

        // Inside the border.
        var textColumns: Int { max(0, columns - 2) }
        var textRows: Int { max(0, rows - 2) }
    }

    private static let sideBySide = 76
    private static let sidePanel = 34...42
    // Two folders and three files inside a border.
    private static let filesRows = 7

    let panels: [(panel: Panel, cells: Cells)]
    // The keys lazygit names under its panels.
    let hintRow: Int?

    init(columns: Int, rows: Int) {
        let hints = rows > Self.filesRows * 2
        let height = max(0, hints ? rows - 1 : rows)
        hintRow = hints ? height : nil
        let files = min(Self.filesRows, height)
        guard columns >= Self.sideBySide else {
            let diff = Cells(column: 0, row: files, columns: columns, rows: height - files)
            let hasDiff = diff.textRows > 0
            let list = Cells(column: 0, row: 0, columns: columns, rows: hasDiff ? files : height)
            panels = hasDiff ? [(.files, list), (.diff, diff)] : [(.files, list)]
            return
        }
        let side = min(max(columns / 3, Self.sidePanel.lowerBound), Self.sidePanel.upperBound)
        var heights: [(Panel, Int)] = [(.files, files)]
        var room = height - files
        for (panel, wanted) in [(Panel.commits, 5), (.status, 3), (.branches, 4)] where room >= wanted {
            heights.append((panel, wanted))
            room -= wanted
        }
        let last = heights.count > 1 ? 1 : 0
        heights[last].1 += room
        let order: [Panel] = [.status, .files, .branches, .commits]
        var row = 0
        var placed: [(Panel, Cells)] = []
        for panel in order {
            guard let rows = heights.first(where: { $0.0 == panel })?.1 else { continue }
            placed.append((panel, Cells(column: 0, row: row, columns: side, rows: rows)))
            row += rows
        }
        placed.append((.diff, Cells(column: side, row: 0, columns: columns - side, rows: height)))
        panels = placed
    }

    func cells(_ panel: Panel) -> Cells? { panels.first { $0.panel == panel }?.cells }

    static func == (a: Self, b: Self) -> Bool {
        a.hintRow == b.hintRow && a.panels.map(\.panel) == b.panels.map(\.panel)
            && a.panels.map(\.cells) == b.panels.map(\.cells)
    }
}
