import AppKit

final class SettingsEmptyState: NSView, ThemeReapplying {
    let addButton: AppButton
    private var tile: NSView?
    private var glyph: NSImageView?
    private var titleLabel: NSTextField?
    private var messageLabel: NSTextField?

    init(symbol: String, title: String, message: String, onAdd: @escaping () -> Void) {
        addButton = AppButton(title: "Add", variant: .primary, onTap: onAdd)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        addButton.isKeyboardFocusable = true

        let tile = NSView()
        self.tile = tile
        tile.translatesAutoresizingMaskIntoConstraints = false
        tile.wantsLayer = true
        let glyph = NSImageView()
        self.glyph = glyph
        glyph.translatesAutoresizingMaskIntoConstraints = false
        glyph.image = IconCatalog.image(symbol, pointSize: ChromeMetrics.Icon.xl, weight: .regular)
        glyph.imageScaling = .scaleProportionallyUpOrDown
        tile.addSubview(glyph)

        let titleLabel = NSTextField(labelWithString: title)
        self.titleLabel = titleLabel
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = ChromeType.font(.title, weight: .semibold)
        titleLabel.alignment = .center
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let messageLabel = NSTextField(wrappingLabelWithString: message)
        self.messageLabel = messageLabel
        messageLabel.translatesAutoresizingMaskIntoConstraints = false
        messageLabel.font = ChromeType.font(.body)
        messageLabel.alignment = .center
        messageLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let stack = NSStackView(views: [tile, titleLabel, messageLabel, addButton])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = ChromeMetrics.Spacing.s8
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: ChromeMetrics.Spacing.s32),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -ChromeMetrics.Spacing.s32),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            tile.widthAnchor.constraint(equalToConstant: ChromeMetrics.Height.xl),
            tile.heightAnchor.constraint(equalTo: tile.widthAnchor),
            glyph.centerXAnchor.constraint(equalTo: tile.centerXAnchor),
            glyph.centerYAnchor.constraint(equalTo: tile.centerYAnchor),
            glyph.widthAnchor.constraint(equalToConstant: ChromeMetrics.Icon.xl),
            glyph.heightAnchor.constraint(equalTo: glyph.widthAnchor),
            messageLabel.widthAnchor.constraint(lessThanOrEqualToConstant: ChromeMetrics.ControlWidth.text),
        ])
        reapplyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: ChromeMetrics.Height.emptyState)
    }

    func reapplyTheme() {
        let chrome = Theme.current.chrome
        tile?.layer?.backgroundColor = chrome.tint(chrome.accent, alpha: ChromeTheme.badgeTint).cgColor
        tile?.layer?.cornerRadius = ChromeMetrics.Radius.tile
        glyph?.contentTintColor = Theme.current.chrome.accent.nsColor
        titleLabel?.textColor = Theme.current.chrome.ink(.normal)
        messageLabel?.textColor = Theme.current.chrome.ink(.muted)
    }
}
