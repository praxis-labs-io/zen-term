import AppKit

extension MachineAdds.Session {
    // The window the person is in, looked up at each prompt and result, since either can come long after onboarding.
    init(window: @escaping () -> WindowController?) {
        weak var owner: WindowController?
        self.init(
            host: .cards(
                show: { card in
                    guard let window = window(), !window.forms.hasCard, window.window.attachedSheet == nil else {
                        return false
                    }
                    owner = window
                    window.presentModal(card, kind: .machineForm)
                    return window.modal?.overlay === card
                },
                hide: { card in
                    if owner?.modal?.overlay === card { owner?.closeModal() }
                }),
            report: { notice, retry in
                guard let window = window() else { return false }
                Self.show(notice, in: window, retry: retry)
                return true
            })
    }

    private static func show(_ notice: MachineAddNotice, in window: WindowController, retry: @escaping () -> Void) {
        guard let action = notice.action else { return window.showToast(notice.toast) }
        window.toasts.showDismissible(notice.toast) { dismiss in
            let act: ToastAction =
                switch action {
                case .copy(let command):
                    ToastAction(title: "Copy Command", kind: .primary) {
                        NSPasteboard.general.replaceContents(with: command)
                        dismiss()
                    }
                case .retry:
                    ToastAction(title: "Try Again", kind: .primary) {
                        dismiss()
                        retry()
                    }
                }
            return [ToastAction(title: "Dismiss", kind: .cancel, run: dismiss), act]
        }
    }
}
