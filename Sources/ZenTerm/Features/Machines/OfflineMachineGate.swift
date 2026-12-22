import ControlProtocol
import Foundation
import TerminalKit

// Refuses a change to an offline machine's workspace, which needs that machine's server or document.
final class OfflineMachineGate {
    // The toast's title. The person just did it, so the verb alone names it, and the title column fits no machine name.
    enum Action: String, CaseIterable {
        case split = "Split"
        case openTab = "Open a Tab"
        case rename = "Rename"
        case move = "Move"
        case close = "Close"
        case openDrawer = "Open a Drawer"
        case closeFloat = "Close Float"
        case closeAgent = "Close Agent"

        static func closing(_ pane: PaneHandle?) -> Action {
            pane?.location == .float || pane?.location == .scratch ? .closeFloat : .close
        }
    }

    // By machine id, which a rename keeps.
    private struct Refusal: Hashable {
        let machine: String
        let action: Action
    }

    private let machines: () -> [TerminalKit.Machine]
    private let show: (ToastContent) -> Void
    private var toasts: [Refusal: ToastThrottle<Bool>] = [:]

    init(machines: @escaping () -> [TerminalKit.Machine], show: @escaping (ToastContent) -> Void) {
        self.machines = machines
        self.show = show
    }

    func offlineState(_ workspace: WorkspaceController?) -> TerminalKit.Machine.State? {
        offlineMachine(workspace)?.state
    }

    // By the workspace's machine id, which a rename keeps.
    private func offlineMachine(_ workspace: WorkspaceController?) -> TerminalKit.Machine? {
        guard let id = workspace?.machineID, let machine = machines().first(where: { $0.id == id }),
            machine.state.isOffline
        else { return nil }
        return machine
    }

    func refuses(_ workspace: WorkspaceController?, _ action: Action, at now: Date = Date()) -> Bool {
        guard let machine = offlineMachine(workspace) else { return false }
        if toasts[Refusal(machine: machine.id, action: action), default: .init()].allows(at: now) {
            show(Self.toast(machine.name, refusing: action))
        }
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
            variant: .info, title: "Can't \(action.rawValue)",
            message: OfflineRefusal.message(machine, breakingAt: "\n"))
    }
}
