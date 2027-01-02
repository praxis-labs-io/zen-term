import AppKit
import ZenTermCore

// The notice for a pane whose terminal surface failed to launch.
enum SurfaceFailureToast {
    static let content = ToastContent(noticeTerminalFailed(reopened: nil))

    static func actions(close: @escaping () -> Void, retry: @escaping () -> Void) -> [ToastAction] {
        [
            ToastAction(title: "Close Pane", kind: .destructive, run: close),
            ToastAction(title: "Retry", kind: .primary, run: retry),
        ]
    }

    // Its only exits are Retry and Close Pane, so the dismiss chords pass it by.
    @discardableResult
    static func show(
        in toasts: ToastPresenter, retry: @escaping () -> Void, close: @escaping () -> Void
    ) -> ToastView {
        weak var toast: ToastView?
        let buttons = actions(
            close: { [weak toasts] in
                toast.map { toasts?.dismiss($0) }
                close()
            },
            retry: { [weak toasts] in
                toast.map { toasts?.dismiss($0) }
                retry()
            })
        let shown = toasts.showSticky(content, actions: buttons, dismissible: false)
        toast = shown
        return shown
    }
}
