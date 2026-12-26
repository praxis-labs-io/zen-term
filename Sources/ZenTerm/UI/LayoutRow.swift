import AppKit

final class LayoutRow: NSView, ThemeReapplying {
    enum MessageKind { case diagnostic, failure }

    private let captionLabel: NSTextField
    private let descriptionLabel: NSTextField?
    private let messageLabel = FormErrorLabel()
    let withoutMessage = NSLayoutGuide()
    private(set) var messageKind: MessageKind?
    var isDimmed = false { didSet { reapplyTheme() } }
    private lazy var destinationHighlight = DestinationHighlight(view: self)

    init(
        caption: String, description: String?, control: NSView, controlWidth: CGFloat?,
        minimumControlHeight: CGFloat = ChromeMetrics.Height.lg, leading: NSView? = nil
    ) {
        let label = SettingsDetail.rowLabel(caption, role: .body, ink: .normal)

        control.setContentHuggingPriority(.defaultHigh, for: .horizontal)

        let (captionColumn, descriptionNote) = LayoutRow.column(primary: label, note: description)
        let leadingColumn: NSView = {
            if let leading {
                let stack = NSStackView(views: [leading, captionColumn])
                stack.orientation = .horizontal
                stack.alignment = .centerY
                stack.spacing = ChromeMetrics.Spacing.s8
                return stack
            }
            return captionColumn
        }()

        captionLabel = label
        descriptionLabel = descriptionNote

        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let controls = NSStackView(views: [leadingColumn, spacer, control])
        controls.orientation = .horizontal
        controls.alignment = .centerY
        controls.spacing = ChromeMetrics.Spacing.s8

        let stack = NSStackView(views: [controls, messageLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = ChromeMetrics.Spacing.s2
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        addLayoutGuide(withoutMessage)
        var constraints = [
            withoutMessage.topAnchor.constraint(equalTo: topAnchor),
            withoutMessage.bottomAnchor.constraint(equalTo: controls.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            controls.widthAnchor.constraint(equalTo: stack.widthAnchor),
            controls.heightAnchor.constraint(greaterThanOrEqualToConstant: minimumControlHeight),
            messageLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ]
        if let controlWidth {
            constraints.append(control.widthAnchor.constraint(equalToConstant: controlWidth))
        }
        NSLayoutConstraint.activate(constraints)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private static func column(primary: NSView, note: String?) -> (NSView, NSTextField?) {
        guard let note else { return (primary, nil) }
        let noteLabel = SettingsDetail.rowLabel(note, role: .caption, ink: .muted)
        let stack = NSStackView(views: [primary, noteLabel])
        stack.orientation = .vertical
        stack.spacing = ChromeMetrics.Spacing.s2
        stack.alignment = .leading
        return (stack, noteLabel)
    }

    func showMessage(_ text: String?, kind: MessageKind = .failure) {
        messageKind = (text == nil) ? nil : kind
        guard let text else { return messageLabel.clear() }
        messageLabel.show(text, tone: kind == .diagnostic ? .warning : .destructive)
    }

    func setDescription(_ text: String) {
        descriptionLabel?.stringValue = text
    }

    func highlightDestination() {
        destinationHighlight.flash(
            Theme.current.chrome.tint(Theme.current.chrome.accent, alpha: ChromeTheme.badgeTint))
    }

    func reapplyTheme() {
        let chrome = Theme.current.chrome
        destinationHighlight.reapply(chrome.tint(chrome.accent, alpha: ChromeTheme.badgeTint))
        captionLabel.textColor =
            isDimmed
            ? chrome.ink(.faint)
            : chrome.ink(.normal)
        descriptionLabel?.textColor = chrome.ink(
            isDimmed ? .faint : .muted)
    }
}
