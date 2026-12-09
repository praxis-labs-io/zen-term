import TerminalKit

// Refuses a change to an offline machine's workspace, which needs that machine's server or document.
final class OfflineMachineGate {
    private let machines: () -> [TerminalKit.Machine]
    private let show: (ToastContent) -> Void
    private var toasts = ToastThrottle<String>()

    init(machines: @escaping () -> [TerminalKit.Machine], show: @escaping (ToastContent) -> Void) {
        self.machines = machines
        self.show = show
    }

    func refuses(_ workspace: WorkspaceController?) -> Bool {
        guard let id = workspace?.machineID, let machine = machines().first(where: { $0.id == id }),
            machine.state.isOffline
        else { return false }
        let name = machine.name
        if toasts.allows(name) { show(Self.toast(name)) }
        return true
    }

    // A confirm can outlast the machine's line, so its action checks again when it runs.
    func rechecking(_ workspace: WorkspaceController?, _ action: @escaping () -> Void) -> () -> Void {
        { [weak self, weak workspace] in
            guard let self, !self.refuses(workspace) else { return }
            action()
        }
    }

    static func toast(_ machine: String) -> ToastContent {
        ToastContent(
            variant: .info, title: "\(machine) Is Not Connected",
            message: "Its workspaces can't change\nuntil \(machine) reconnects.")
    }
}
