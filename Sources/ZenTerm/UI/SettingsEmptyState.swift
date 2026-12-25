import AppKit

final class SettingsEmptyState: NSView, ThemeReapplying {
    private var tile: NSView?
    private var glyph: NSImageView?
    private var titleLabel: NSTextField?
    private var messageLabel: NSTextField?

    init(symbol: String, title: String, message: String) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setContentHuggingPriority(.defaultLow, for: .vertical)
        setContentCompressionResistancePriority(.defaultLow, for: .vertical)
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

        let stack = NSStackView(views: [tile, titleLabel, messageLabel])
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
            glyph.widthAnchor.constraint(equalToConstant: ChromeMetrics.Icon.md),
            glyph.heightAnchor.constraint(equalTo: glyph.widthAnchor),
            messageLabel.widthAnchor.constraint(
                lessThanOrEqualToConstant: ChromeMetrics.ControlWidth.emptyStateMessage),
        ])
        reapplyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func reapplyTheme() {
        let chrome = Theme.current.chrome
        tile?.layer?.backgroundColor = chrome.raised(.float).cgColor
        tile?.layer?.borderColor = chrome.fill(alpha: ChromeTheme.hairline).cgColor
        tile?.layer?.borderWidth = ChromeMetrics.Border.width
        tile?.layer?.cornerRadius = ChromeMetrics.Radius.tile
        glyph?.contentTintColor = chrome.ink(.muted)
        titleLabel?.textColor = Theme.current.chrome.ink(.normal)
        messageLabel?.textColor = Theme.current.chrome.ink(.muted)
    }
}
