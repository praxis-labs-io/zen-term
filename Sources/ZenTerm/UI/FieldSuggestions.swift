import Foundation

// What SuggestionField's list holds: the suggestions the query matches, the highlight, and whether the list is up.
struct FieldSuggestions {
    let leading: ListRow.Leading
    private(set) var suggestions: [String] = []
    private(set) var notes: [String: String] = [:]
    private(set) var matches: [String] = []
    private(set) var highlighted = 0
    private(set) var isOpen = false

    var highlightedSuggestion: String? { matches.indices.contains(highlighted) ? matches[highlighted] : nil }

    var rows: [ListRow.Content] {
        matches.map { ListRow.Content(title: $0, note: notes[$0], leading: leading) }
    }

    init(leading: ListRow.Leading) { self.leading = leading }

    // An empty query lists them in this order, and a tie in a query's score keeps it.
    mutating func setSuggestions(_ suggestions: [String], notes: [String: String] = [:]) {
        self.suggestions = suggestions
        self.notes = notes
    }

    mutating func query(_ text: String) {
        matches = matching(text)
        highlighted = 0
        isOpen = !matches.isEmpty
    }

    mutating func keepsArrow(_ delta: Int, query text: String) -> Bool {
        guard isOpen else {
            guard delta > 0 else { return false }
            query(text)
            return isOpen
        }
        if let next = KeyboardFocus.step(from: highlighted, delta: delta, count: matches.count) { highlighted = next }
        return true
    }

    mutating func point(at index: Int) -> Bool {
        guard isOpen, index != highlighted, matches.indices.contains(index) else { return false }
        highlighted = index
        return true
    }

    var pick: String? { isOpen ? highlightedSuggestion : nil }

    mutating func close() {
        isOpen = false
        matches = []
        highlighted = 0
    }

    private func matching(_ query: String) -> [String] {
        let ranked = ranked(for: query)
        return ranked == [query] ? [] : ranked
    }

    private func ranked(for query: String) -> [String] {
        guard !query.isEmpty else { return suggestions }
        let scored = suggestions.enumerated().compactMap { index, suggestion -> (String, Int, Int)? in
            guard let score = FuzzyMatch.score(query, suggestion) else { return nil }
            return (suggestion, suggestion == query ? Int.max : score, index)
        }
        return scored.sorted { $0.1 == $1.1 ? $0.2 < $1.2 : $0.1 > $1.1 }.map(\.0)
    }
}
