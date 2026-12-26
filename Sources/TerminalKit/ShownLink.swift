// Whether the screen itself spells a link out under the pointer, so the person reads the target they click.
enum ShownLink {
    static func covers(_ link: String, at point: TerminalGridPoint, row: (Int) -> TerminalGridRow?) -> Bool {
        let link = Array(link.unicodeScalars)
        guard !link.isEmpty, let clicked = row(point.row), clicked.cells.indices.contains(point.column) else {
            return false
        }
        let reach = link.count / clicked.cells.count + 1
        var top = point.row
        while point.row - top < reach, row(top)?.continues == true { top -= 1 }
        var bottom = point.row
        while bottom - point.row < reach, row(bottom)?.wraps == true { bottom += 1 }

        var shown: [Unicode.Scalar] = []
        var pointed: Range<Int>?
        for index in top...bottom {
            for (column, cell) in (row(index)?.cells ?? []).enumerated() where cell.width > 0 {
                let start = shown.count
                shown.append(contentsOf: (cell.text.isEmpty ? " " : cell.text).unicodeScalars)
                if index == point.row, column <= point.column { pointed = start..<shown.count }
            }
        }
        guard let pointed else { return false }
        let first = max(0, pointed.upperBound - link.count)
        let last = min(pointed.lowerBound, shown.count - link.count)
        return first <= last && (first...last).contains { shown[$0..<$0 + link.count].elementsEqual(link) }
    }
}
