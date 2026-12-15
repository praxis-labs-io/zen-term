import TerminalKit

// The name each machine had when last listed, by id, so a workspace keyed by an id it no longer lists still shows one.
enum MachineNames {
    private static var byID: [String: String] = [:]
    private static var listedIDs: Set<String> = []

    static func remember(_ name: String, for id: String) { byID[id] = name }

    static func remember(_ machines: [TerminalKit.Machine]) {
        for machine in machines { byID[machine.id] = machine.name }
        listedIDs = Set(machines.map(\.id))
    }

    // Nil for a machine the last listing left out.
    static func listed(_ id: String) -> String? { listedIDs.contains(id) ? byID[id] : nil }

    static func name(_ id: String) -> String { byID[id] ?? id }
}
