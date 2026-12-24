import AppKit

final class ShowcaseHeading: NSView, ThemeReapplying {
    private static let maxWidth = ChromeMetrics.Modal.wide
    private let heading = BalancedLabel(font: ChromeType.Showcase.heading, wrapWidth: maxWidth)
    var subtitle: String {
        get { detail.stringValue }
        set { if newValue != subtitle { detail.stringValue = newValue } }
    }

    private let detail = BalancedLabel(font: ChromeType.Showcase.supporting, wrapWidth: maxWidth)

    init(_ title: String, subtitle: String = "") {
        super.init(frame: .zero)
        heading.stringValue = title
        detail.stringValue = subtitle
        for label in [heading, detail] {
            addSubview(label)
            label.setContentCompressionResistancePriority(.required, for: .vertical)
            label.centerXAnchor.constraint(equalTo: centerXAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            heading.topAnchor.constraint(equalTo: topAnchor),
            detail.topAnchor.constraint(
                equalTo: heading.bottomAnchor, constant: subtitle.isEmpty ? 0 : ChromeMetrics.Spacing.s6),
            detail.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(rewrap), name: NSView.frameDidChangeNotification, object: self)
        reapplyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc private func rewrap() {
        guard bounds.width > 0 else { return }
        heading.wrapWidth = min(Self.maxWidth, bounds.width)
        detail.wrapWidth = heading.wrapWidth
    }

    func reapplyTheme() {
        heading.textColor = Theme.current.chrome.ink(.normal)
        detail.textColor = Theme.current.chrome.ink(.subtle)
    }
}
