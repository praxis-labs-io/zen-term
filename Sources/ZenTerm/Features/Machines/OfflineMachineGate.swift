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

        static func closing(_ pane: PaneHandle?) -> Action { pane?.location == .float ? .closeFloat : .close }
    }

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
        guard let name = workspace?.machine, let state = machines().first(where: { $0.name == name })?.state,
            state.isOffline
        else { return nil }
        return state
    }

    func refuses(_ workspace: WorkspaceController?, _ action: Action, at now: Date = Date()) -> Bool {
        guard offlineState(workspace) != nil, let name = workspace?.machine else { return false }
        if toasts[Refusal(machine: name, action: action), default: .init()].allows(at: now) {
            show(Self.toast(name, refusing: action))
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
            message: "\(machine) is not connected, so\nits workspaces can't change.")
    }
}
