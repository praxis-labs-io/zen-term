// The panes waiting on a parent pane that does not show its terminal yet, each under the one parent its latest labels
// name, so labels that later name another parent or none never come back stale.
struct ParentWaits<Child: AnyObject> {
    private var waits: [String: [(child: Child, labels: [String: String])]] = [:]

    mutating func set(_ child: Child, waitingOn parent: String?, labels: [String: String]) {
        for key in waits.keys { waits[key]?.removeAll { $0.child === child } }
        waits = waits.filter { !$0.value.isEmpty }
        if let parent { waits[parent, default: []].append((child, labels)) }
    }

    mutating func take(_ parent: String) -> [(child: Child, labels: [String: String])] {
        waits.removeValue(forKey: parent) ?? []
    }

    mutating func renameParents(_ renamed: (String) -> String?) {
        waits = Dictionary(waits.map { (renamed($0.key) ?? $0.key, $0.value) }) { $0 + $1 }
    }
}
