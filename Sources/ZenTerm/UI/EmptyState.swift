import AppKit

final class EmptyState: NSView, ThemeReapplying {
    private let titleLabel: NSTextField
    private let messageLabel: NSTextField

    var message: String {
        get { messageLabel.stringValue }
        set { messageLabel.stringValue = newValue }
    }

    convenience init(icon: ProcessIcon, title: String, message: String) {
        self.init(mark: IconBadge(process: icon, size: .large), title: title, message: message)
    }

    init(mark: NSView, title: String, message: String, action: NSView? = nil) {
        titleLabel = NSTextField(labelWithString: title)
        messageLabel = NSTextField(wrappingLabelWithString: message)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setContentHuggingPriority(.defaultLow, for: .vertical)
        setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = ChromeType.font(.title, weight: .semibold)
        titleLabel.alignment = .center
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        messageLabel.translatesAutoresizingMaskIntoConstraints = false
        messageLabel.font = ChromeType.font(.body)
        messageLabel.alignment = .center
        messageLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let stack = NSStackView(views: [mark, titleLabel, messageLabel])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = ChromeMetrics.Spacing.s8
        if let action {
            stack.addArrangedSubview(action)
            stack.setCustomSpacing(ChromeMetrics.Spacing.s16, after: messageLabel)
        }
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: ChromeMetrics.Spacing.s32),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -ChromeMetrics.Spacing.s32),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.topAnchor.constraint(greaterThanOrEqualTo: topAnchor),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
            messageLabel.widthAnchor.constraint(
                lessThanOrEqualToConstant: ChromeMetrics.ControlWidth.emptyStateMessage),
        ])
        reapplyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func reapplyTheme() {
        let chrome = Theme.current.chrome
        titleLabel.textColor = chrome.ink(.normal)
        messageLabel.textColor = Theme.current.chrome.ink(.muted)
    }
}
