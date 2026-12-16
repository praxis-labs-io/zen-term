import Foundation

// What a field's suggestion list holds: its sections, the suggestions the query matches, the highlight, and whether
// the list is up.
struct FieldSuggestions {
    struct Suggestion: Equatable {
        // The owner's own handle on the suggestion, since two can read the same.
        var id: Int
        var text: String
        var row: ListRow.Content
        var searchAliases: [String] = []
        var trailingSymbol: String?
        var returnHint: HintFooter.Hint?
    }

    struct Section: Equatable {
        var caption: String?
        var suggestions: [Suggestion]
        // The most matches shown at once, since each keystroke builds every shown row again. A query searches them all.
        var shownLimit = Int.max
    }

    // A field whose Return submits what was typed highlights nothing until an arrow or the pointer picks a row.
    let highlightsFirstMatch: Bool
    private(set) var sections: [Section] = []
    private(set) var shown: [Section] = []
    private(set) var highlighted: Int?
    private(set) var isOpen = false

    var suggestions: [Suggestion] { sections.flatMap(\.suggestions) }
    var matches: [Suggestion] { shown.flatMap(\.suggestions) }
    var highlightedSuggestion: Suggestion? { highlighted.flatMap { matches.indices.contains($0) ? matches[$0] : nil } }

    init(highlightsFirstMatch: Bool = true) { self.highlightsFirstMatch = highlightsFirstMatch }

    // An empty query lists each section in this order, and a tie in a query's score keeps it.
    mutating func setSections(_ sections: [Section]) { self.sections = sections }

    mutating func query(_ text: String) {
        shown = matching(text)
        isOpen = !shown.isEmpty
        highlighted = isOpen && highlightsFirstMatch ? 0 : nil
    }

    mutating func keepsArrow(_ delta: Int, query text: String) -> Bool {
        guard isOpen else {
            guard delta > 0 else { return false }
            query(text)
            return isOpen
        }
        let count = matches.count
        if let highlighted {
            if let next = KeyboardFocus.step(from: highlighted, delta: delta, count: count) { self.highlighted = next }
        } else {
            highlighted = KeyboardFocus.step(from: nil, delta: delta, count: count)
        }
        return true
    }

    mutating func point(at index: Int) -> Bool {
        guard isOpen, index != highlighted, matches.indices.contains(index) else { return false }
        highlighted = index
        return true
    }

    var pick: Suggestion? { isOpen ? highlightedSuggestion : nil }

    mutating func close() {
        isOpen = false
        shown = []
        highlighted = nil
    }

    private func matching(_ query: String) -> [Section] {
        let ranked = sections.compactMap { section -> Section? in
            let kept = Self.ranked(section.suggestions, for: query)
            guard !kept.isEmpty else { return nil }
            return Section(caption: section.caption, suggestions: Array(kept.prefix(section.shownLimit)))
        }
        return ranked.flatMap(\.suggestions).map(\.text) == [query] ? [] : ranked
    }

    private static func ranked(_ suggestions: [Suggestion], for query: String) -> [Suggestion] {
        guard !query.isEmpty else { return suggestions }
        let scored = suggestions.enumerated().compactMap { index, suggestion -> (Suggestion, Int, Int)? in
            let texts = [suggestion.text] + suggestion.searchAliases
            guard let score = texts.compactMap({ FuzzyMatch.score(query, $0) }).max() else { return nil }
            return (suggestion, suggestion.text == query ? Int.max : score, index)
        }
        return scored.sorted { $0.1 == $1.1 ? $0.2 < $1.2 : $0.1 > $1.1 }.map(\.0)
    }
}
