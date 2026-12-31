// What an add's toast says when it ends with no step on screen to show it.
struct MachineAddNotice: Equatable {
    enum Action: Equatable {
        case copy(command: String)
        case retry
    }

    let toast: ToastContent
    let action: Action?

    init?(_ setup: MachineSetup) {
        let display = MachineSetupDisplay.of(setup.state, job: setup.job)
        switch (setup.state, display.line) {
        case (.done(.added(let machine)), _):
            let name = machine.id.map { MachineAppearance.load($0).title(machine.name) } ?? machine.name
            toast = ToastContent(
                variant: display.needs == nil ? .positive : .info, title: "Machine Added",
                message: display.needs ?? "\(name)'s workspaces are in the sidebar.")
            action = display.lingerCommand.map { .copy(command: $0) }
        case (.failed, .message(let reason, _)):
            toast = ToastContent(variant: .warning, title: "Add Machine Failed", message: reason)
            action = .retry
        default: return nil
        }
    }
}

extension MachineSetupDisplay {
    var needs: String? {
        lingerCommand.map { [lingerNote, $0].compactMap(\.self).joined(separator: "\n") } ?? folderNote
    }
}
