import TerminalKit

// The Edit Machine form and the setup card a window presents, and how each leads to the other.
@MainActor
enum MachineCards {
    struct Host {
        let actions: MachineFormOverlay.Actions
        let machines: () -> [TerminalKit.Machine]
        // Closes whatever card is showing first.
        let present: (ModalOverlay) -> Void
        let close: () -> Void
        let openSettings: (_ focusing: String?) -> Void
    }

    static func form(_ machine: TerminalKit.Machine, host: Host) -> MachineFormOverlay {
        let neighbour = neighbour(of: machine, in: host.machines())
        return MachineFormOverlay(
            machine: machine, actions: host.actions,
            lookUp: { id in host.machines().first { $0.id == id } },
            logIn: { machine in host.present(logIn(machine, host: host)) },
            onDone: { outcome in
                switch outcome {
                case .renamed: host.openSettings(machine.id)
                case .removed: host.openSettings(neighbour?.id)
                }
            },
            onCancel: { host.openSettings(machine.id) },
            onDismiss: host.close)
    }

    static func setup(running action: MachineAction?, host: Host) -> MachineSetupOverlay {
        MachineSetupOverlay(actions: host.actions, machines: host.machines(), running: action, onClose: host.close)
    }

    // Settings opens it, so closing it either way returns to Settings, as the form does.
    static func add(host: Host) -> MachineSetupOverlay {
        MachineSetupOverlay(actions: host.actions, machines: host.machines()) { host.openSettings(nil) }
    }

    // ssh's questions need the setup card, and the form comes back after it with the state the server reports.
    static func logIn(_ machine: TerminalKit.Machine, host: Host) -> MachineSetupOverlay {
        MachineSetupOverlay(actions: host.actions, machines: host.machines(), running: .logIn(machine: machine.name)) {
            guard let current = host.machines().first(where: { $0.id == machine.id }) else {
                return host.openSettings(nil)
            }
            host.present(form(current, host: host))
        }
    }

    private static func neighbour(
        of machine: TerminalKit.Machine, in machines: [TerminalKit.Machine]
    ) -> TerminalKit.Machine? {
        guard let index = machines.firstIndex(where: { $0.id == machine.id }) else { return nil }
        if machines.indices.contains(index + 1) { return machines[index + 1] }
        return index > 0 ? machines[index - 1] : nil
    }
}
