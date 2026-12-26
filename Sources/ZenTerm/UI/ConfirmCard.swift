import AppKit

final class ConfirmCard: ModalShell, ModalOverlay {
    static let width: CGFloat = 300
    static let shortcutsWidth: CGFloat = 380

    private let onConfirm: () -> Void
    private let onCancelButton: (() -> Void)?
    private let start: ConfirmPrompt.Start
    private weak var keyboardHolder: NSView?

    private let header: ModalHeader
    private let messageLabel = NSTextField(labelWithString: "")
    private let details: NSView?
    private let cancelButton: AppButton
    private let confirmButton: AppButton

    convenience init(_ prompt: ConfirmPrompt, onCancel: @escaping () -> Void, onConfirm: @escaping () -> Void) {
        let message: String
        let details: NSView?
        var width = Self.width
        switch prompt.body {
        case .message(let text): (message, details) = (text, nil)
        case .checklist(let items): (message, details) = ("", ConfirmCardChecklist(items: items))
        case .shortcuts(let changes):
            (message, details) = ("", ConfirmCardShortcuts(changes: changes))
            width = Self.shortcutsWidth
        }
        self.init(
            title: prompt.title, message: message, details: details, width: width, cancelLabel: prompt.cancelLabel,
            confirmLabel: prompt.confirmLabel, confirmVariant: prompt.confirmVariant, start: prompt.start,
            onCancelButton: prompt.onCancelButton, onCancel: onCancel, onConfirm: onConfirm)
    }

    private init(
        title: String, message: String, details: NSView?, width: CGFloat, cancelLabel: String,
        confirmLabel: String, confirmVariant: AppButton.Variant, start: ConfirmPrompt.Start,
        onCancelButton: (() -> Void)?, onCancel: @escaping () -> Void,
        onConfirm: @escaping () -> Void
    ) {
        self.details = details
        self.onConfirm = onConfirm
        self.onCancelButton = onCancelButton
        self.start = start
        header = ModalHeader(title: title)
        cancelButton = AppButton(title: cancelLabel, variant: .secondary)
        confirmButton = AppButton(title: confirmLabel, variant: confirmVariant)
        super.init(width: width, onCancel: onCancel)
        embed(buildContent(message: message))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func focusInitialResponder() {
        switch start {
        case .onConfirm: focus(confirmButton)
        case .unfocused: window?.makeFirstResponder(self)
        }
    }

    // Back to the button the person last moved to, so a focus change they did not make never turns Cancel into Quit.
    func reclaimKeyboard() {
        guard let keyboardHolder else { return focusInitialResponder() }
        focus(keyboardHolder)
    }

    override func focus(_ view: NSView?) {
        keyboardHolder = view ?? keyboardHolder
        super.focus(view)
    }

    override var acceptsFirstResponder: Bool { start == .unfocused }

    override func keyDown(with event: NSEvent) {
        guard KeyboardFocus.isFocused(self, in: window), case .tab(let shift) = KeyboardFocus.key(for: event) else {
            return super.keyDown(with: event)
        }
        focus(shift ? confirmButton : cancelButton)
    }

    override func reapplyTheme() {
        super.reapplyTheme()
        messageLabel.textColor = Theme.current.chrome.ink(.muted)
    }

    private func buildContent(message: String) -> NSStackView {
        messageLabel.font = ChromeType.font(.small)
        messageLabel.textColor = Theme.current.chrome.ink(.muted)
        messageLabel.lineBreakMode = .byWordWrapping
        messageLabel.maximumNumberOfLines = 0
        messageLabel.stringValue = message

        cancelButton.onTap = { [weak self] in
            guard let self, !self.isDismissing else { return }
            self.cancel()
            self.onCancelButton?()
        }
        confirmButton.onTap = { [weak self] in
            guard let self, !self.isDismissing else { return }
            self.onConfirm()
        }
        for button in [cancelButton, confirmButton] {
            button.isKeyboardFocusable = true
        }
        confirmButton.onArrowLeft = { [weak self] in self?.focus(self?.cancelButton) }
        cancelButton.onArrowRight = { [weak self] in self?.focus(self?.confirmButton) }
        confirmButton.onTab = { [weak self] in self?.focus(self?.cancelButton) }
        cancelButton.onTab = { [weak self] in self?.focus(self?.confirmButton) }
        cancelButton.onBacktab = { [weak self] in self?.focus(self?.confirmButton) }
        confirmButton.onBacktab = { [weak self] in self?.focus(self?.cancelButton) }

        let footer = ModalActionBar(trailing: [cancelButton, confirmButton])

        let content = NSStackView(views: [header, details ?? messageLabel, footer])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = ChromeMetrics.Spacing.modalSectionGap
        content.edgeInsets = ChromeMetrics.Spacing.modalInsets
        content.translatesAutoresizingMaskIntoConstraints = false
        for view in content.arrangedSubviews {
            view.widthAnchor.constraint(
                equalTo: content.widthAnchor,
                constant: -(ChromeMetrics.Spacing.modalInsets.left + ChromeMetrics.Spacing.modalInsets.right)
            ).isActive = true
        }
        return content
    }
}
