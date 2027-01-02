import ControlProtocol
import ServerKit

import struct ZenTermCore.OpenedPage

nonisolated struct PaneRecord: Equatable {
    var name: String?
    var parent: Int?
    // A page's parent terminal as `<server id>/t7`, which outlives the token of the pane showing it.
    var parentAddress: String?
    var outlivesParent = false
    // Read from a layout an older app wrote, and not yet seen on the pane's terminal as labels.
    var labelsPending = false
    // A stored page that names its parent by token alone. Another launch or Mac minted that token, so it closes no page.
    var parentUnconfirmed = false
    // Whether the terminal's last loaded labels said its agent ended a turn nobody saw.
    var turnUnseen = false

    func closes(with closing: Set<Int>) -> Bool {
        guard let parent, !outlivesParent, !parentUnconfirmed else { return false }
        return closing.contains(parent)
    }

    func openedPage(_ token: Int) -> OpenedPage {
        OpenedPage(id: Int64(token), parent: parentAddress, outlivesParent: outlivesParent)
    }

    func hasSameParent(as other: PaneRecord) -> Bool {
        guard parentAddress == nil, other.parentAddress == nil else { return parentAddress == other.parentAddress }
        return parent == other.parent
    }

    // A relaunch can give the parent's pane a new token, so a page reads the token of the pane that shows it now.
    func followingParent(_ tokenShowing: (String) -> Int?) -> PaneRecord {
        guard let parentAddress else { return self }
        var record = self
        record.parent = tokenShowing(parentAddress)
        return record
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
