import ControlProtocol
import ServerKit

nonisolated struct PaneRecord: Equatable {
    var name: String?
    var parent: Int?
    var outlivesParent = false
    // Read from a layout an older app wrote, and not yet seen on the pane's terminal as labels.
    var labelsPending = false
    // Whether the terminal's last loaded labels said its agent ended a turn nobody saw.
    var turnUnseen = false

    func closes(with closing: Set<Int>) -> Bool { closes { closing.contains($0) } }

    func closes(whenGone isGone: (Int) -> Bool) -> Bool {
        guard let parent, !outlivesParent else { return false }
        return isGone(parent)
    }

    // Name, parent and outlive-parent live on the pane's server terminal, so every Mac that shows it reads the same.
    var serverLabels: [String: String] {
        var labels: [String: String] = [:]
        labels[ServerLabel.name] = name
        labels[ServerLabel.parent] = parent.map(String.init)
        if outlivesParent { labels[ServerLabel.outlivesParent] = "true" }
        return labels
    }

    // An unlabeled terminal keeps the record, and a record from an older layout returns the labels to give it.
    mutating func load(_ labels: [String: String]) -> [String: String] {
        turnUnseen = labels[ServerLabel.turnUnseen] == "true"
        guard !Set(labels.keys).isDisjoint(with: ServerLabel.record) else { return labelsPending ? serverLabels : [:] }
        name = labels[ServerLabel.name]
        parent = labels[ServerLabel.parent].flatMap(Int.init)
        outlivesParent = labels[ServerLabel.outlivesParent] == "true"
        labelsPending = false
        return [:]
    }
}
