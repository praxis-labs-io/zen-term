import TerminalKit

// libghostty reports no output, so each check reads from a mark at the screen the last check read, down to the bottom.
final class OutputWatch {
    private struct Spot {
        let mark: TerminalGridMark
        let counted: Int
        let alternate: Bool
        let resumes: Bool
    }

    let needle: String
    private var spots: [Spot] = []
    // A surface with no grid yet has printed nothing, so its first readable screen is all new output.
    private let startsBlank: Bool

    init(needle: String, surface: TerminalSurface?) {
        self.needle = needle
        startsBlank = surface?.grid == nil
        _ = sawNeedle(in: surface)
    }

    // Rows above the screen are settled, so the screen alone is read in one go and becomes the next check's baseline.
    func sawNeedle(in surface: TerminalSurface?) -> Bool {
        guard let grid = surface?.grid, grid.rowCount > 0, let screenTop = lineStart(grid, at: grid.screenTop)
        else { return false }
        let alternate = grid.showsAlternateScreen
        let (start, counted) = baseline(grid, screenTop: screenTop, alternate: alternate)
        guard let mark = grid.mark(TerminalGridPoint(row: max(screenTop, start), column: 0)),
            case .at(let from) = mark.place, let end = grid.lastCell(of: grid.rowCount - 1),
            let screen = grid.text(from: from, to: end)
        else { return false }
        var settled = ""
        if from.row > start {
            guard let end = grid.lastCell(of: from.row - 1),
                let text = grid.text(from: TerminalGridPoint(row: start, column: 0), to: end)
            else { return false }
            settled = text
        }
        let primary = alternate ? spots.first { !$0.alternate } ?? resumeSpot(grid) : nil
        let showing = Spot(mark: mark, counted: count(screen), alternate: alternate, resumes: false)
        spots = (primary.map { [$0] } ?? []) + [showing]
        return count(settled) + count(screen) > counted
    }

    // A screen with no spot counts all of a fresh alternate or a pane that started blank, and only new text on the primary.
    private func baseline(_ grid: TerminalGrid, screenTop: Int, alternate: Bool) -> (row: Int, counted: Int) {
        guard !spots.isEmpty else { return startsBlank ? (0, 0) : (screenTop, .max) }
        guard let spot = spots.first(where: { $0.alternate == alternate }) else {
            return alternate || startsBlank ? (0, 0) : (screenTop, .max)
        }
        switch spot.mark.place {
        case .at(let point):
            return (spot.resumes ? lineStart(grid, at: point.row) ?? point.row : point.row, spot.counted)
        case .aside, .gone: return alternate ? (0, 0) : (0, spot.counted)
        }
    }

    // Under a full-screen program, the primary screen's new output starts on its cursor's line, below what it showed before.
    private func resumeSpot(_ grid: TerminalGrid) -> Spot? {
        guard !startsBlank, let mark = grid.markPrimaryCursor() else { return nil }
        return Spot(mark: mark, counted: 0, alternate: false, resumes: true)
    }

    private func lineStart(_ grid: TerminalGrid, at row: Int) -> Int? {
        var row = row
        while row > 0 {
            guard let current = grid.row(row) else { return nil }
            guard current.continues else { break }
            row -= 1
        }
        return row
    }

    private func count(_ text: String) -> Int {
        text.components(separatedBy: needle).count - 1
    }
}
