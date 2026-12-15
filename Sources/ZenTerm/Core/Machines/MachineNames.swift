import TerminalKit

// The name each machine had when last listed, by id, so a workspace keyed by an id it no longer lists still shows one.
enum MachineNames {
    private static var byID: [String: String] = [:]

    static func remember(_ name: String, for id: String) { byID[id] = name }

    static func remember(_ machines: [TerminalKit.Machine]) {
        for machine in machines { byID[machine.id] = machine.name }
    }

    static func known(_ id: String) -> String? { byID[id] }

    static func name(_ id: String) -> String { known(id) ?? id }
}
