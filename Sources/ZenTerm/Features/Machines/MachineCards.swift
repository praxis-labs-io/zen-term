import TerminalKit

// The Edit Machine form and the setup card a window presents, and how each leads to the other.
@MainActor
enum MachineCards {
    struct Host {
        let actions: MachineFormOverlay.Actions
        let machines: () -> [TerminalKit.Machine]
        // Closes whatever card is showing first.
        let present: (ModalOverlay) -> Void
        let presentWithoutLeaving: ((ModalOverlay) -> Void)?
        let close: () -> Void
        let showToast: (ToastContent) -> Void
        let openSettings: (_ focusing: String?) -> Void
        let openSettingsEditor: ((_ focusing: String, _ draftName: String) -> Void)?
        let resumeSettingsEditor: ((_ focusing: String, _ draftName: String) -> Void)?

        init(
            actions: MachineFormOverlay.Actions, machines: @escaping () -> [TerminalKit.Machine],
            present: @escaping (ModalOverlay) -> Void,
            presentWithoutLeaving: ((ModalOverlay) -> Void)? = nil, close: @escaping () -> Void,
            showToast: @escaping (ToastContent) -> Void, openSettings: @escaping (_ focusing: String?) -> Void,
            openSettingsEditor: ((_ focusing: String, _ draftName: String) -> Void)? = nil,
            resumeSettingsEditor: ((_ focusing: String, _ draftName: String) -> Void)? = nil
        ) {
            self.actions = actions
            self.machines = machines
            self.present = present
            self.presentWithoutLeaving = presentWithoutLeaving
            self.close = close
            self.showToast = showToast
            self.openSettings = openSettings
            self.openSettingsEditor = openSettingsEditor
            self.resumeSettingsEditor = resumeSettingsEditor
        }
    }

    static func form(_ machine: TerminalKit.Machine, draftName: String? = nil, host: Host) -> MachineFormOverlay {
        let neighbour = neighbour(of: machine, in: host.machines())
        return MachineFormOverlay(
            machine: machine, actions: host.actions,
            lookUp: { id in host.machines().first { $0.id == id } },
            draftName: draftName,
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

    static func setup(running job: MachineSetup.Job?, host: Host) -> MachineSetupOverlay {
        MachineSetupOverlay(actions: host.actions, machines: host.machines(), running: job, onClose: host.close)
    }

    // A palette opened earlier can offer Reconnect after a dial has started, so only an unreachable machine dials.
    static func run(_ action: MachineAction?, host: Host) {
        guard case .reconnect(let machine) = action else {
            return host.present(setup(running: action?.job, host: host))
        }
        host.close()
        guard host.machines().first(where: { $0.name == machine })?.state == .unreachable else { return }
        host.actions.reconnect(machine) { failure in
            guard let failure else { return }
            host.showToast(reconnectFailedToast(machine: machine, reason: failure.localizedDescription))
        }
    }

    static func reconnectFailedToast(machine: String, reason: String) -> ToastContent {
        ToastContent(
            variant: .warning, title: "Reconnect Failed", message: "Couldn't reconnect to \(machine): \(reason)")
    }

    // Settings opens it, so closing it either way returns to Settings, as the form does.
    static func add(host: Host) -> MachineSetupOverlay {
        MachineSetupOverlay(actions: host.actions, machines: host.machines()) { host.openSettings(nil) }
    }

    // ssh's questions need the setup card, and the form comes back after it with the state the server reports.
    static func logIn(_ machine: TerminalKit.Machine, draftName: String? = nil, host: Host) -> MachineSetupOverlay {
        MachineSetupOverlay(actions: host.actions, machines: host.machines(), running: .logIn(machine: machine.name)) {
            guard let current = host.machines().first(where: { $0.id == machine.id }) else {
                return host.openSettings(nil)
            }
            if let draftName, let resumeSettingsEditor = host.resumeSettingsEditor {
                resumeSettingsEditor(current.id, draftName)
            } else if let draftName, let openSettingsEditor = host.openSettingsEditor {
                openSettingsEditor(current.id, draftName)
            } else {
                let form = form(current, draftName: draftName, host: host)
                if draftName != nil, let presentWithoutLeaving = host.presentWithoutLeaving {
                    presentWithoutLeaving(form)
                } else {
                    host.present(form)
                }
            }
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
