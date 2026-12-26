// The workspaces a window's empty machines have been asked to open, and why the last try failed.
struct MachineOpenings {
    private var waiting: Set<String?> = []
    private var failures: [String?: String] = [:]

    func isWaiting(on machine: String?) -> Bool { waiting.contains(machine) }

    // False while the machine is still answering an earlier request.
    mutating func begin(on machine: String?) -> Bool {
        guard waiting.insert(machine).inserted else { return false }
        failures[machine] = nil
        return true
    }

    mutating func end(on machine: String?) { waiting.remove(machine) }

    mutating func fail(on machine: String?, because reason: String) { failures[machine] = reason }

    mutating func forgetFailure(on machine: String?) { failures[machine] = nil }

    func state(on machine: String?, needsUpdate: Bool) -> MachineEmptyView.State {
        if needsUpdate { return .needsUpdate }
        if isWaiting(on: machine) { return .opening }
        return failures[machine].map { .failed($0) } ?? .ready
    }
}
