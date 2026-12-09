import Foundation
import PaneKit

// The window's toast copy, built here so the Component Gallery shows what the app shows.
extension WindowController {
    static func diagnosticsExportedToast(file: String) -> ToastContent {
        ToastContent(
            variant: .positive, title: "Diagnostics Exported",
            message: "Saved \(file). It holds your logs and system info.")
    }

    static func diagnosticsExportFailedToast(reason: String) -> ToastContent {
        ToastContent(
            variant: .warning, title: "Export Failed", message: "Couldn't write the diagnostics file: \(reason)")
    }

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

    static func loginFailedToast(host: String) -> ToastContent {
        ToastContent(variant: .warning, title: "Couldn't Connect to", titleTail: " \(host)", message: nil)
    }

    static func floatsStayLocalToast(host: String) -> ToastContent {
        ToastContent(
            variant: .info, title: "Tool Floats", message: "Tool floats run on this Mac, not on \(host).")
    }

    static func newWorktreeMissingToast(name: String) -> ToastContent {
        ToastContent(
            variant: .warning, title: "Couldn't Open New Worktree",
            message: "\(name) is no longer in the workspaces file.")
    }

    static func worktreeCreateFailedToast(reason: String) -> ToastContent {
        ToastContent(variant: .warning, title: "Couldn't Create the Worktree", message: reason)
    }

    static func carryLostToast(_ lost: String) -> ToastContent {
        ToastContent(variant: .warning, title: "Couldn't Copy Everything", message: "\(lost).")
    }

    static func openInAnotherWindowToast(name: String) -> ToastContent {
        ToastContent(
            variant: .info, title: "Open in Another Window",
            message: "Close \(name) from the window it is open in.")
    }

    static func worktreeRemoveFailedToast(name: String, reason: String) -> ToastContent {
        ToastContent(variant: .warning, title: "Couldn't Remove \(name)", message: reason)
    }

    static func reorderToolFloatsFailedToast(reason: String) -> ToastContent {
        ToastContent(
            variant: .warning, title: "Couldn't Reorder Tool Floats",
            message: "Failed to update the config file: \(reason)")
    }

    static func reorderWorkspacesFailedToast(reason: String) -> ToastContent {
        ToastContent(
            variant: .warning, title: "Couldn't Reorder Workspaces",
            message: "Failed to update the workspaces file: \(reason)")
    }

    static let claudeSetUpToast = ToastContent(
        variant: .positive, title: "Claude Code Can Use zen", message: "New Claude sessions load the zen skill.")

    static let claudeUpdatedToast = ToastContent(
        variant: .info, title: "Updated zen for Claude Code", message: "New Claude sessions load it.")

    static func claudeSetupFailureToast(title: String, reason: String) -> ToastContent {
        ToastContent(variant: .warning, title: title, message: reason)
    }

    static let piSetUpToast = ToastContent(
        variant: .positive, title: "Pi Can Use zen", message: "New Pi sessions load the zen skill.")

    static let piUpdatedToast = ToastContent(
        variant: .info, title: "Updated zen for Pi", message: "New Pi sessions load it.")

    static func piSetupFailureToast(title: String, reason: String) -> ToastContent {
        ToastContent(variant: .warning, title: title, message: reason)
    }

    static func nothingWaitingToast(elsewhere: Bool) -> ToastContent {
        ToastContent(
            variant: .info,
            title: elsewhere ? "Waiting in Another Window" : "Nothing Is Waiting",
            message: elsewhere
                ? "An agent is waiting in another window."
                : "No agent in this window is asking for you.\nThe sidebar lists the ones that are.")
    }

    static func keepAwakeEndedToast(_ release: KeepAwake.Release, panesHolding: Int = 0) -> ToastContent {
        let after: String
        switch panesHolding {
        case 0: after = "Your Mac can sleep again."
        case 1: after = "A pane still holds your Mac awake."
        default: after = "\(panesHolding) panes still hold your Mac awake."
        }
        switch release {
        case .agentsFinished:
            return ToastContent(variant: .info, title: "Keep Awake Ended", message: "Agents finished.\n\(after)")
        case .timeUp(let duration):
            return ToastContent(
                variant: .info, title: "Keep Awake Ended", message: "\(timeUpPhrase(duration))\n\(after)")
        case .battery(let percent):
            return ToastContent(
                variant: .warning, title: "Keep Awake Ended", message: "Battery is at \(percent)%.\n\(after)")
        }
    }

    static func keepAwakeRefusedToast(_ refusal: KeepAwake.Refusal) -> ToastContent {
        switch refusal {
        case .nothingWorking:
            return ToastContent(variant: .info, title: "Keep Awake Didn't Start", message: "No agents are working.")
        case .battery(let percent, let stop):
            return ToastContent(
                variant: .warning, title: "Keep Awake Didn't Start",
                message: "Battery is at \(percent)%, below the \(stop)% stop.")
        }
    }

    private static func timeUpPhrase(_ duration: TimeInterval) -> String {
        let minutes = Int(duration / 60)
        if minutes == 1 { return "The minute is up." }
        guard minutes % 60 == 0 else { return "The \(minutes) minutes are up." }
        let hours = minutes / 60
        return hours == 1 ? "The hour is up." : "The \(hours) hours are up."
    }

    static func worktreeRemovedToast(name: String) -> ToastContent {
        ToastContent(variant: .warning, title: "Worktree Removed", message: "\(name) is no longer on disk.")
    }

    static func worktreeRemovedActions(close: @escaping () -> Void) -> [ToastAction] {
        [ToastAction(title: "Close Workspace", kind: .primary, run: close)]
    }

    static func configDiagnosticsActions(
        dismiss: @escaping () -> Void, openSettings: @escaping () -> Void
    ) -> [ToastAction] {
        [
            ToastAction(title: "Dismiss", kind: .cancel, run: dismiss),
            ToastAction(title: "Open Settings", kind: .primary, run: openSettings),
        ]
    }

    static func conflictToast(_ conflict: KeybindConflict) -> ToastContent {
        ToastContent(variant: .warning, title: conflict.headline, message: conflict.message)
    }

    static func conflictActions(
        _ conflict: KeybindConflict, revert: @escaping () -> Void, accept: @escaping () -> Void
    ) -> [ToastAction] {
        var actions: [ToastAction] = []
        if conflict.isRevertable { actions.append(ToastAction(title: "Revert", kind: .cancel, run: revert)) }
        if conflict.isAcceptable { actions.append(ToastAction(title: "Accept", kind: .primary, run: accept)) }
        return actions
    }

    struct AgentSetupPrompt {
        let title: String
        let message: String
        let confirm: String
        let decline: String

        var content: ToastContent { ToastContent(variant: .info, title: title, message: message) }

        func actions(confirmed: @escaping () -> Void, declined: @escaping () -> Void) -> [ToastAction] {
            [
                ToastAction(title: confirm, kind: .primary, run: confirmed),
                ToastAction(title: decline, kind: .cancel, run: declined),
            ]
        }
    }

    static func claudeSetupOffer(in folder: String) -> AgentSetupPrompt {
        AgentSetupPrompt(
            title: "Teach Claude Code to Use zen?", message: claudeSetupOfferMessage(in: folder),
            confirm: "Set Up", decline: "Don't Ask Again")
    }

    static let claudeUpdateOffer = AgentSetupPrompt(
        title: "Update zen for Claude Code?", message: claudeUpdateOfferMessage, confirm: "Update",
        decline: "Skip This Version")

    static func piSetupOffer(in folder: String) -> AgentSetupPrompt {
        AgentSetupPrompt(
            title: "Teach Pi to Use zen?", message: piSetupOfferMessage(in: folder),
            confirm: "Set Up", decline: "Don't Ask Again")
    }

    static let piUpdateOffer = AgentSetupPrompt(
        title: "Update zen for Pi?", message: piUpdateOfferMessage, confirm: "Update",
        decline: "Skip This Version")

    static let surfaceFailureToast = ToastContent(
        variant: .warning, title: "Terminal Didn't Start", message: "The terminal surface failed to launch.")

    // Its only exits are Retry and Close Pane, so it sets no onClose and the dismiss chords pass it by.
    @discardableResult
    static func showSurfaceFailureToast(
        in toasts: ToastPresenter, retry: @escaping () -> Void, close: @escaping () -> Void
    ) -> ToastView {
        weak var toast: ToastView?
        let actions = surfaceFailureActions(
            close: { [weak toasts] in
                toast.map { toasts?.dismiss($0) }
                close()
            },
            retry: { [weak toasts] in
                toast.map { toasts?.dismiss($0) }
                retry()
            })
        let shown = toasts.showSticky(surfaceFailureToast, actions: actions)
        toast = shown
        return shown
    }

    static func surfaceFailureActions(close: @escaping () -> Void, retry: @escaping () -> Void) -> [ToastAction] {
        [
            ToastAction(title: "Close Pane", kind: .destructive, run: close),
            ToastAction(title: "Retry", kind: .primary, run: retry),
        ]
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
