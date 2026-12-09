import TerminalKit

// Refuses a change to an offline machine's workspace, which needs that machine's server or document.
final class OfflineMachineGate {
    // What the toast says was refused. The person just did it, so the verb alone names it.
    enum Action: String, CaseIterable {
        case split = "Split"
        case openTab = "Open a Tab"
        case rename = "Rename"
        case move = "Move"
        case close = "Close"
        case openDrawer = "Open a Drawer"
        case closeFloat = "Close Float"
        case closeAgent = "Close Agent"

        static func closing(_ pane: PaneHandle?, agent: Bool) -> Action {
            if pane?.location == .float { return .closeFloat }
            return agent ? .closeAgent : .close
        }
    }

    private struct Refusal: Equatable {
        let machine: String
        let action: Action
    }

    private let machines: () -> [TerminalKit.Machine]
    private let show: (ToastContent) -> Void
    private var toasts = ToastThrottle<Refusal>()

    init(machines: @escaping () -> [TerminalKit.Machine], show: @escaping (ToastContent) -> Void) {
        self.machines = machines
        self.show = show
    }

    func refuses(_ workspace: WorkspaceController?, _ action: Action) -> Bool {
        guard let name = workspace?.machine,
            machines().first(where: { $0.name == name })?.state.isOffline == true
        else { return false }
        if toasts.allows(Refusal(machine: name, action: action)) { show(Self.toast(name, refusing: action)) }
        return true
    }

    // A confirm can outlast the machine's line, so its change checks again when it runs.
    func rechecking(
        _ workspace: WorkspaceController?, _ action: Action, _ change: @escaping () -> Void
    ) -> () -> Void {
        { [weak self, weak workspace] in
            guard let self, !self.refuses(workspace, action) else { return }
            change()
        }
    }

    static func toast(_ machine: String, refusing action: Action) -> ToastContent {
        ToastContent(
            variant: .info, title: "Can't \(action.rawValue): \(machine) Is Not Connected",
            message: "Its workspaces can't change\nuntil \(machine) reconnects.")
    }
}
