import Foundation

// What IconPickerField's grid holds: the sections, every symbol in reading order, and the highlighted cell.
struct IconGrid {
    static let columns = 8

    let sections: [IconCatalog.Section]
    let symbols: [String]
    // Vertical moves walk rows, not a column stride, because a "Current" section is a row of one.
    private let rows: [Range<Int>]
    private(set) var highlighted = 0

    var highlightedSymbol: String? { symbols.indices.contains(highlighted) ? symbols[highlighted] : nil }

    init(including selected: String, leading: IconCatalog.Section? = nil) {
        var catalog = IconCatalog.sections(including: selected)
        if let leading {
            if leading.symbols.contains(selected) && !IconCatalog.all.contains(selected) { catalog.removeFirst() }
            catalog.insert(leading, at: 0)
        }
        sections = catalog
        symbols = sections.flatMap(\.symbols)
        var bounds: [Range<Int>] = []
        var start = 0
        for section in sections {
            for chunk in stride(from: 0, to: section.symbols.count, by: Self.columns) {
                let length = min(Self.columns, section.symbols.count - chunk)
                bounds.append(start..<(start + length))
                start += length
            }
        }
        rows = bounds
    }

    mutating func open(on selected: String) {
        highlighted = symbols.firstIndex(of: selected) ?? 0
    }

    mutating func move(_ delta: Int) {
        guard !symbols.isEmpty else { return }
        highlighted = min(max(highlighted + delta, 0), symbols.count - 1)
    }

    mutating func moveVertically(_ delta: Int) {
        guard let row = rows.firstIndex(where: { $0.contains(highlighted) }) else { return }
        let column = highlighted - rows[row].lowerBound
        let target = rows[min(max(row + delta, 0), rows.count - 1)]
        highlighted = target.lowerBound + min(column, target.count - 1)
    }
}
