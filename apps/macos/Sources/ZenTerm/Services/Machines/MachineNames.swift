import TerminalKit

// The name each machine had when last listed, by id, so a workspace keyed by an id it no longer lists still shows one,
// and the state of each machine the last listing holds.
enum MachineNames {
    private static var byID: [String: String] = [:]
    private static var states: [String: TerminalKit.Machine.State] = [:]

    static func remember(_ name: String, for id: String) { byID[id] = name }

    static func remember(_ machines: [TerminalKit.Machine]) {
        for machine in machines { byID[machine.id] = machine.name }
        states = Dictionary(machines.map { ($0.id, $0.state) }) { first, _ in first }
    }

    // Nil for a machine the last listing left out.
    static func listed(_ id: String) -> String? { states[id] == nil ? nil : byID[id] }

    // Nil for a machine that is not offline, or that the last listing left out.
    static func offlineState(_ id: String) -> TerminalKit.Machine.State? {
        states[id].flatMap { $0.isOffline ? $0 : nil }
    }

    static func name(_ id: String) -> String { byID[id] ?? id }

    // The name in `machines`, which can be newer than the last one remembered here.
    static func name(_ id: String, listed machines: [TerminalKit.Machine]) -> String {
        machines.first { $0.id == id }?.name ?? name(id)
    }
}
