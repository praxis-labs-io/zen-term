import ControlProtocol

nonisolated struct PaneRecord: Equatable {
    var name: String?
    var parent: Int?
    var firstTask: FirstTask?
    var outlivesParent = false
    var closesOnExit = false
    // Read from a layout an older app wrote, and not yet seen on the pane's terminal as labels.
    var labelsPending = false

    // Name, parent and outlive-parent live on the pane's server terminal, so every Mac that shows it reads the same.
    var serverLabels: [String: String] {
        var labels: [String: String] = [:]
        labels[ServerLabel.name] = name
        labels[ServerLabel.parent] = parent.map(String.init)
        if outlivesParent { labels[ServerLabel.outlivesParent] = "true" }
        return labels
    }

    // A terminal labeled by none of them is one no `zen pane run` started, or one an older app did. The record keeps
    // what it holds, and one an older app wrote returns the labels its terminal is missing.
    mutating func load(_ labels: [String: String]) -> [String: String] {
        guard !Set(labels.keys).isDisjoint(with: ServerLabel.record) else { return labelsPending ? serverLabels : [:] }
        name = labels[ServerLabel.name]
        parent = labels[ServerLabel.parent].flatMap(Int.init)
        outlivesParent = labels[ServerLabel.outlivesParent] == "true"
        labelsPending = false
        return [:]
    }
}
