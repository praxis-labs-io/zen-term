import AppKit

final class SettingsQuestion: NSView {
    private let cancel: AppButton
    private let answer: (Bool) -> Void

    init(_ prompt: ConfirmPrompt, answer: @escaping (Bool) -> Void) {
        self.answer = answer
        cancel = AppButton(title: prompt.cancelLabel, variant: .secondary)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let accept = AppButton(title: prompt.confirmLabel, variant: prompt.confirmVariant)
        cancel.onTap = { [weak self] in self?.decline() }
        accept.onTap = { [weak self] in self?.answer(true) }
        for (button, other) in [(cancel, accept), (accept, cancel)] {
            button.isKeyboardFocusable = true
            button.onTab = { [weak other] in other?.window?.makeFirstResponder(other) }
            button.onBacktab = button.onTab
        }
        cancel.onArrowRight = cancel.onTab
        accept.onArrowLeft = accept.onTab
        let message = FormErrorLabel()
        if case .message(let text) = prompt.body { message.show(text, tone: .muted) }
        let actions = ModalActionBar(trailing: [cancel, accept])
        let rows = FormCard.verticalStack(
            [SectionCaption(prompt.title), message, actions], spacing: ChromeMetrics.Spacing.s4)
        rows.translatesAutoresizingMaskIntoConstraints = false
        let content = FormCard.insetRow(rows)
        addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.topAnchor.constraint(equalTo: topAnchor),
            content.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func focusCancel() { window?.makeFirstResponder(cancel) }
    func decline() { answer(false) }
}
