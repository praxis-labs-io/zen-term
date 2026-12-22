// A chain of nested splits on one axis, read as a flat list. A weight is a member's share of the run with no gap.
struct PaneRun {
    struct Member {
        var node: PaneNode
        var weight: Double
    }

    var axis: SplitAxis
    private(set) var members: [Member]

    init?(flattening node: PaneNode) {
        guard let axis = node.splitAxis else { return nil }
        self.axis = axis
        members = Self.members(of: node, on: axis, weight: 1)
    }

    private static func members(of node: PaneNode, on axis: SplitAxis, weight: Double) -> [Member] {
        guard case .split(_, axis, let ratio, let a, let b) = node else { return [Member(node: node, weight: weight)] }
        return members(of: a, on: axis, weight: weight * ratio)
            + members(of: b, on: axis, weight: weight * (1 - ratio))
    }

    func rebuilt(newSplit: () -> SplitID) -> PaneNode {
        var node = members[members.count - 1].node
        var total = members[members.count - 1].weight
        for member in members.dropLast().reversed() {
            total += member.weight
            node = .split(
                id: newSplit(), axis: axis, ratio: total > 0 ? member.weight / total : 0.5, a: member.node, b: node)
        }
        return node
    }

    func index(of ref: PaneNode.Ref) -> Int? {
        members.firstIndex { $0.node.ref == ref }
    }

    mutating func insert(_ node: PaneNode, at index: Int) {
        let total = members.reduce(0) { $0 + $1.weight }
        let count = Double(members.count)
        for position in members.indices { members[position].weight *= count / (count + 1) }
        members.insert(Member(node: node, weight: total / (count + 1)), at: index)
    }

    mutating func exchangeNodes(_ first: Int, _ second: Int) {
        (members[first].node, members[second].node) = (members[second].node, members[first].node)
    }

    mutating func reverse() { members.reverse() }

    mutating func equalize() {
        for position in members.indices { members[position].weight = 1 }
    }

    mutating func mapNodes(_ transform: (PaneNode) -> PaneNode) {
        for position in members.indices { members[position].node = transform(members[position].node) }
    }
}
