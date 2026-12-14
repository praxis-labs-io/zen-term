import Foundation
import PaneKit

// The window's toast copy, built here so the Component Gallery shows what the app shows.
extension WindowController {
    static func floatBlockedToast(isPane: Bool, name: String?) -> ToastContent {
        isPane
            ? ToastContent(
                variant: .info, title: "Float Pane",
                message: "\(name ?? "This float pane") is open. Close it to get back to your panes.")
            : ToastContent(
                variant: .info, title: "Tool Float",
                message: "\(name ?? "This tool") is open. Close it to get back to your panes.")
    }

    static func sidebarHint(for direction: Direction, sidebarDocked: Bool) -> String? {
        guard direction == .left, !sidebarDocked else { return nil }
        let chord = CommandCatalog.spec(for: .toggleSidebar).shortcut
        return chord.isEmpty ? nil : "Press \(chord) to show the sidebar."
    }

    // Keyed by the refusal, so a row refused for another reason still says why inside the throttle.
    static func newWorktreeRefusedToast(
        _ refusal: SidebarController.NewWorktreeRefusal,
        throttle: inout ToastThrottle<SidebarController.NewWorktreeRefusal>, at now: Date = Date()
    ) -> ToastContent? {
        throttle.allows(refusal, at: now) ? newWorktreeRefusedToast(refusal) : nil
    }

    static func newWorktreeRefusedToast(_ refusal: SidebarController.NewWorktreeRefusal) -> ToastContent {
        ToastContent(variant: .info, title: "New Worktree", message: refusal.message)
    }

    static func nothingWaitingToast(elsewhere: Bool) -> ToastContent {
        ToastContent(
            variant: .info,
            title: elsewhere ? "Waiting in Another Window" : "Nothing Is Waiting",
            message: elsewhere
                ? "An agent is waiting in another window."
                : "No agent in this window is asking for you.\nThe sidebar lists the ones that are.")
    }

    static func worktreeRemovedToast(name: String) -> ToastContent {
        ToastContent(variant: .warning, title: "Worktree Removed", message: "\(name) is no longer on disk.")
    }

    static func worktreeRemovedActions(close: @escaping () -> Void) -> [ToastAction] {
        [ToastAction(title: "Close Workspace", kind: .primary, run: close)]
    }

    static func waitingCardToast(title: String, titleTail: String?, message: String) -> ToastContent {
        ToastContent(variant: .info, title: title, titleTail: titleTail, message: message, icon: "bell.fill")
    }

    static func completedCardToast(
        _ variant: ToastVariant, title: String, titleTail: String?, message: String
    ) -> ToastContent {
        ToastContent(variant: variant, title: title, titleTail: titleTail, message: message)
    }

    static func attentionCardActions(
        shortcut: @escaping () -> String, dismiss: @escaping () -> Void, open: @escaping () -> Void
    ) -> [ToastAction] {
        [
            ToastAction(title: "Dismiss", kind: .cancel, run: dismiss),
            ToastAction(title: "Switch", kind: .primary, shortcut: shortcut, run: open),
        ]
    }
}
