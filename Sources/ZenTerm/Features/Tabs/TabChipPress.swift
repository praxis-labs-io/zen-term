// One press of a tab chip. It selects on the release, unless it became a drag or was the second of a double-click.
struct TabChipPress {
    private var selects = false

    mutating func begin(isSecondOfPair: Bool) { selects = !isSecondOfPair }

    mutating func becameDrag() { selects = false }

    // Whether the release selects the tab.
    mutating func end(inside: Bool) -> Bool {
        defer { selects = false }
        return selects && inside
    }
}
