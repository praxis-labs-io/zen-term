import Foundation
import TerminalKit

// The order this Mac shows its added machines in. The server lists them in the order they were added.
struct MachineOrder {
    static let didChange = Notification.Name("ZenTerm.machineOrderDidChange")
    private static let key = "machineOrder"
    var defaults: UserDefaults = .standard

    func arranged(_ machines: [TerminalKit.Machine]) -> [TerminalKit.Machine] {
        let saved = defaults.stringArray(forKey: Self.key) ?? []
        let place = Dictionary(saved.enumerated().map { ($1, $0) }) { first, _ in first }
        return machines.enumerated()
            .sorted {
                (place[$0.element.id] ?? saved.count, $0.offset) < (place[$1.element.id] ?? saved.count, $1.offset)
            }
            .map(\.element)
    }

    func move(_ id: String, by delta: Int, among machines: [TerminalKit.Machine]) -> Bool {
        var ids = arranged(machines).map(\.id)
        guard let from = ids.firstIndex(of: id), ids.indices.contains(from + delta) else { return false }
        ids.swapAt(from, from + delta)
        defaults.set(ids, forKey: Self.key)
        NotificationCenter.default.post(name: Self.didChange, object: defaults)
        return true
    }
}
