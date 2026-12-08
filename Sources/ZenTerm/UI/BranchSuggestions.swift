import Foundation

// What BranchField's suggestion list holds: the branches the query matches, the highlight, and whether the list is up.
struct BranchSuggestions {
    private(set) var branches: [String] = []
    private(set) var notes: [String: String] = [:]
    private(set) var matches: [String] = []
    private(set) var highlighted = 0
    private(set) var isOpen = false

    var highlightedBranch: String? { matches.indices.contains(highlighted) ? matches[highlighted] : nil }

    var rows: [ListRow.Content] {
        matches.map { ListRow.Content(title: $0, note: notes[$0], leading: .symbol("arrow.branch")) }
    }

    mutating func setBranches(_ branches: Set<String>, notes: [String: String]) {
        self.branches = branches.sorted()
        self.notes = notes
    }

    mutating func query(_ text: String) {
        matches = suggestions(for: text)
        highlighted = 0
        isOpen = !matches.isEmpty
    }

    // False when the arrow leaves the field: Up, or Down with nothing to list.
    mutating func arrow(_ delta: Int, query text: String) -> Bool {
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

    mutating func pick() -> String? {
        guard isOpen, let branch = highlightedBranch else { return nil }
        commit()
        return branch
    }

    mutating func commit() {
        isOpen = false
        matches = []
    }

    mutating func close() { isOpen = false }

    private func suggestions(for query: String) -> [String] {
        let ranked = ranked(for: query)
        return ranked == [query] ? [] : ranked
    }

    private func ranked(for query: String) -> [String] {
        guard !query.isEmpty else { return branches }
        let scored = branches.compactMap { branch -> (String, Int)? in
            guard let score = FuzzyMatch.score(query, branch) else { return nil }
            return (branch, branch == query ? Int.max : score)
        }
        return scored.sorted { $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 > $1.1 }.map(\.0)
    }
}
