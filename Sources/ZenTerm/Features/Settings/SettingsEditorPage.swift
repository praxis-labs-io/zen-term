import AppKit

final class SettingsEditorPage {
    weak var owner: SettingsOverlay?
    let back = AppButton(title: "Back", variant: .secondary)
    let exitToNav: () -> Void
    private(set) var header: NSView?
    private(set) var footer: ModalActionBar?
    private(set) var body: NSView?

    init(owner: SettingsOverlay?, exitToNav: @escaping () -> Void, onBack: @escaping () -> Void) {
        self.owner = owner
        self.exitToNav = exitToNav
        back.isKeyboardFocusable = true
        back.onTap = onBack
    }

    func install(header: ModalHeader, fields: [NSView], footer: ModalActionBar) {
        let title = NSStackView(views: [back, header])
        title.orientation = .horizontal
        title.alignment = .centerY
        title.spacing = ChromeMetrics.Spacing.modalSectionGap
        title.translatesAutoresizingMaskIntoConstraints = false
        back.setContentHuggingPriority(.required, for: .horizontal)
        header.setContentHuggingPriority(.defaultLow, for: .horizontal)
        self.header = FormCard.insetRow(title)
        self.footer = footer
        let content = FormCard.verticalStack(fields, spacing: ChromeMetrics.Spacing.modalSectionGap)
        content.detachesHiddenViews = true
        content.translatesAutoresizingMaskIntoConstraints = false
        body = SettingsDetail.scroll(for: content)
    }
}
