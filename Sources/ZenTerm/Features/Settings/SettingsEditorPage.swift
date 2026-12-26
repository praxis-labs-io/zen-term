import AppKit

final class SettingsEditorPage {
    weak var owner: SettingsOverlay?
    let back: AppButton
    let exitToNav: () -> Void
    let header: NSView
    private(set) var footer: ModalActionBar?
    private(set) var footerView: NSView?
    private(set) var body: NSView?

    init(
        owner: SettingsOverlay?, destination: String, exitToNav: @escaping () -> Void, onBack: @escaping () -> Void
    ) {
        self.owner = owner
        self.exitToNav = exitToNav
        back = AppButton(title: "Back to \(destination)", variant: .link, arrow: .back, onTap: onBack)
        back.alignsByTitle = true
        back.isKeyboardFocusable = true
        back.setContentHuggingPriority(.required, for: .horizontal)
        header = FormCard.insetRow(ModalActionBar(leading: [back], trailing: []))
    }

    func install(fields: [NSView], footer: ModalActionBar) {
        install(fields: fields, footerView: FormCard.insetRow(footer), footer: footer)
    }

    func install(fields: [NSView], footerView: NSView, footer: ModalActionBar? = nil) {
        self.footer = footer
        self.footerView = footerView
        let content = FormCard.verticalStack(fields, spacing: ChromeMetrics.Spacing.modalSectionGap)
        content.detachesHiddenViews = true
        content.translatesAutoresizingMaskIntoConstraints = false
        body = SettingsDetail.scroll(for: content)
    }
}
