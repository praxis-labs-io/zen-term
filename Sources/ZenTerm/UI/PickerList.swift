import Foundation

// What a PopoverPicker's list holds: the query, the items it lists in order, and the highlighted item, by item index.
struct PickerList {
    struct Catalog {
        var titles: [String]
        var restingOrder: [Int]
        var opening: Int?
        var current: Int?
        var keepsRestingOrder: Bool
        var parents: [Int: Int]

        init(
            titles: [String], restingOrder: [Int]? = nil, opening: Int? = nil, current: Int? = nil,
            keepsRestingOrder: Bool = false, parents: [Int: Int] = [:]
        ) {
            self.titles = titles
            self.restingOrder = restingOrder ?? Array(titles.indices)
            self.opening = opening
            self.current = current
            self.keepsRestingOrder = keepsRestingOrder
            self.parents = parents
        }
    }

    enum Redraw: Equatable {
        case none
        case highlight
        case rows
    }

    private(set) var catalog = Catalog(titles: [])
    private(set) var query = ""
    private(set) var visible: [Int] = []
    private(set) var highlighted = 0
    private var matched: Set<Int> = []

    var pick: Int? { visible.contains(highlighted) ? highlighted : nil }

    mutating func open(_ catalog: Catalog) {
        self.catalog = catalog
        query = ""
        refilter()
        highlighted = openingHighlight
    }

    mutating func type(_ text: String, in catalog: Catalog) -> Redraw {
        self.catalog = catalog
        query = text
        let before = visible
        refilter()
        guard visible == before else {
            highlighted = query.isEmpty ? openingHighlight : filteredHighlight
            return .rows
        }
        guard !query.isEmpty, !matched.contains(highlighted) else { return .none }
        highlighted = filteredHighlight
        return .highlight
    }

    mutating func reload(_ catalog: Catalog, keeping kept: Int?) {
        self.catalog = catalog
        refilter()
        if let kept, visible.contains(kept) {
            highlighted = kept
        } else {
            highlighted = query.isEmpty ? openingHighlight : filteredHighlight
        }
    }

    mutating func move(_ delta: Int) -> Bool {
        guard
            let next = KeyboardFocus.step(from: visible.firstIndex(of: highlighted), delta: delta, count: visible.count)
        else { return false }
        highlighted = visible[next]
        return true
    }

    mutating func point(at index: Int) -> Bool {
        guard index != highlighted, visible.contains(index) else { return false }
        highlighted = index
        return true
    }

    mutating func close() { query = "" }

    private var openingHighlight: Int { catalog.opening ?? visible.first ?? 0 }

    private var filteredHighlight: Int {
        let matches = visible.filter(matched.contains)
        return matches.first { $0 != catalog.current } ?? matches.first ?? highlighted
    }

    private mutating func refilter() {
        guard !query.isEmpty else {
            matched = []
            visible = catalog.restingOrder
            return
        }
        let titles = catalog.titles
        let ranked =
            titles.indices
            .compactMap { index -> (index: Int, score: Int)? in
                guard let score = FuzzyMatch.score(query, titles[index]) else { return nil }
                return (index, score)
            }
            .sorted { $0.score == $1.score ? $0.index < $1.index : $0.score > $1.score }
            .map(\.index)
        matched = Set(ranked)
        guard catalog.keepsRestingOrder else {
            visible = ranked
            return
        }
        let kept = matched.union(ranked.compactMap { catalog.parents[$0] })
        visible = catalog.restingOrder.filter(kept.contains)
    }
}
