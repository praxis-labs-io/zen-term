import AppKit

final class KeybindRow: NSView, ThemeReapplying {
    enum MessageKind: Equatable {
        case diagnostic
        case explanation
        case notice
        case failure
    }

    let action: ReservedChord
    private(set) var chip: KeybindChip?
    private var titleLabel: NSTextField?
    private var messageLabel: FormErrorLabel?
    private(set) var messageKind: MessageKind?
    private var lastShortcut = ""
    private lazy var destinationHighlight = DestinationHighlight(view: self)

    init(action: ReservedChord) {
        self.action = action
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: ChromeMetrics.Height.settingsRow)
    }

    func install(_ chip: KeybindChip) {
        self.chip = chip
        let label = SettingsDetail.rowLabel(CommandCatalog.title(for: action), role: .body, ink: .normal)
        titleLabel = label
        let messageLabel = FormErrorLabel()
        self.messageLabel = messageLabel

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let controls = NSStackView(views: [label, spacer, chip])
        controls.orientation = .horizontal
        controls.alignment = .centerY
        controls.spacing = ChromeMetrics.Spacing.s8

        let stack = NSStackView(views: [controls, messageLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = ChromeMetrics.Spacing.s2
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            controls.widthAnchor.constraint(equalTo: stack.widthAnchor),
            controls.heightAnchor.constraint(greaterThanOrEqualToConstant: ChromeMetrics.Height.settingsRow),
            messageLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func render(currentShortcut: String) {
        lastShortcut = currentShortcut
        chip?.render(shortcut: currentShortcut)
    }

    func setCapturing(_ capturing: Bool) { chip?.setCapturing(capturing) }

    func showMessage(_ text: String?, kind: MessageKind = .failure) {
        guard let messageLabel else { return }
        messageKind = (text == nil) ? nil : kind
        guard let text else { return messageLabel.clear() }
        messageLabel.show(text, tone: KeybindRow.tone(for: kind))
    }

    private static func tone(for kind: MessageKind) -> FormErrorLabel.Tone {
        switch kind {
        case .diagnostic, .notice: return .warning
        case .explanation: return .muted
        case .failure: return .destructive
        }
    }
    func focusChip() { if let chip { window?.makeFirstResponder(chip) } }

    func highlightDestination() {
        destinationHighlight.flash(
            Theme.current.chrome.tint(Theme.current.chrome.accent, alpha: ChromeTheme.badgeTint))
    }

    func reapplyTheme() {
        let chrome = Theme.current.chrome
        destinationHighlight.reapply(chrome.tint(chrome.accent, alpha: ChromeTheme.badgeTint))
        titleLabel?.textColor = chrome.ink(.normal)
        chip?.render(shortcut: lastShortcut)
    }
}
