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
        guard let name = workspace?.machine,
            machines().first(where: { $0.name == name })?.state.isOffline == true
        else { return false }
        if toasts.allows(name) { show(Self.toast(name)) }
        return true
    }

    static func toast(_ machine: String) -> ToastContent {
        ToastContent(
            variant: .info, title: "\(machine) Is Not Connected",
            message: "Its workspaces can't change\nuntil \(machine) reconnects.")
    }
}
