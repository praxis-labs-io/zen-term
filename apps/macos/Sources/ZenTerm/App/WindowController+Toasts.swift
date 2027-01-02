import Foundation
import PaneKit
import ZenTermCore

// The window's toast copy, built here so the Component Gallery shows what the app shows.
extension WindowController {
    static func floatBlockedToast(isPane: Bool, name: String?) -> ToastContent {
        ToastContent(noticeFloatOpen(pane: isPane, name: name))
    }

    static func sidebarHint(for direction: PaneKit.Direction, sidebarDocked: Bool) -> String? {
        let chord = CommandCatalog.spec(for: .command(.toggleSidebar)).shortcut
        return noticeSidebarHint(
            direction: direction.shared, sidebarShown: sidebarDocked, chord: chord.isEmpty ? nil : chord)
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

    static func worktreeRemovedToast(name: String) -> ToastContent {
        ToastContent(variant: .warning, title: "Worktree Removed", message: "\(name) is no longer on disk.")
    }

    static func worktreeRemovedActions(close: @escaping () -> Void) -> [ToastAction] {
        [ToastAction(title: "Close Workspace", kind: .primary, run: close)]
    }
}
