import Foundation
import TerminalKit
import ZenTermCore

// Keeps the order a person gave this Mac's added machines. The server lists them in the order they were added.
struct SavedMachineOrder {
    static let didChange = Notification.Name("ZenTerm.machineOrderDidChange")
    private static let key = "machineOrder"
    var defaults: UserDefaults = .standard

    private var saved: [String] { defaults.stringArray(forKey: Self.key) ?? [] }

    func arranged(_ machines: [TerminalKit.Machine]) -> [TerminalKit.Machine] {
        let byID = Dictionary(machines.map { ($0.id, $0) }) { first, _ in first }
        return machinesArranged(listed: machines.map(\.id), saved: saved).compactMap { byID[$0] }
    }

    func move(_ id: String, by delta: Int, among machines: [TerminalKit.Machine]) -> Bool {
        guard let ids = machinesMoving(id: id, delta: Int64(delta), listed: machines.map(\.id), saved: saved) else {
            return false
        }
        defaults.set(ids, forKey: Self.key)
        NotificationCenter.default.post(name: Self.didChange, object: defaults)
        return true
    }
}
