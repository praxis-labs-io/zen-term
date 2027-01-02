import AppKit

// Keeps one window's entry point and dialog on the flow's current offer, showing one of the two at a time.
@MainActor
final class UpdatePresenter {
    private let flow: UpdateFlow
    private weak var display: UpdateDisplay?
    private let openLink: (URL) -> Void
    private var observer: NSObjectProtocol?

    init(flow: UpdateFlow, display: UpdateDisplay, openLink: @escaping (URL) -> Void) {
        self.flow = flow
        self.display = display
        self.openLink = openLink
        observer = NotificationCenter.default.addObserver(
            forName: .updateFlowDidChange, object: flow, queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.render() }
        }
        flow.add(self)
        render()
    }

    isolated deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    var isShowingDialog: Bool { display?.updateDialog != nil }

    func openDialog() {
        guard let display, !isShowingDialog, let content = UpdateDialogContent(flow.offer) else { return }
        display.presentUpdateDialog(
            UpdateDialog(
                flow: flow, content: content, openLink: openLink,
                onClose: { [weak display] in display?.closeUpdateDialog() },
                onLeave: { [weak self] in self?.render() }))
        render()
    }

    private func render() {
        guard let display else { return }
        if let content = UpdateDialogContent(flow.offer) {
            display.updateDialog?.update(to: content)
        } else {
            display.closeUpdateDialog()
        }
        display.showUpdateEntry(isShowingDialog ? nil : UpdateEntryPoint(flow.offer))
    }
}
