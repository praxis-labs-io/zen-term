import AppKit

// The lit top of the update dialog: the mark, the version and the heading, and the link when there are no notes.
final class UpdateDialogHeader: NSView, ThemeReapplying {
    private static let markGap = ChromeMetrics.Spacing.s8

    private let mark = GlyphView()
    private let versionLabel = NSTextField(labelWithString: "")
    private let headingLabel = NSTextField(labelWithString: "")

    init(heading: UpdateDialogContent.Heading, link: NSView?) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let origami = BrandMark.image("origami")
        origami?.size = NSSize(width: ChromeMetrics.Icon.slot, height: ChromeMetrics.Icon.slot)
        mark.image = origami
        mark.setAccessibilityElement(false)
        versionLabel.font = ChromeType.font(.body, weight: .medium)

        let rows: [NSView]
        let isPlain: Bool
        switch heading {
        case .highlights(let version, let title):
            isPlain = false
            versionLabel.stringValue = "ZenTerm \(version)"
            let font = ChromeType.Showcase.heading
            headingLabel.attributedStringValue = NSAttributedString(
                string: title, attributes: [.font: font, .kern: font.pointSize * ChromeType.Showcase.titleTracking])
            rows = [Self.row([mark, versionLabel]), headingLabel]
        case .plain(let title):
            isPlain = true
            headingLabel.font = ChromeType.font(.display)
            headingLabel.stringValue = title
            rows = [Self.row([mark, headingLabel])]
        }
        for label in [versionLabel, headingLabel] {
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }

        let column = NSStackView(views: rows)
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = ChromeMetrics.Spacing.s8
        let glass = LitGlassView()
        for view in [glass, column] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        let insets = ChromeMetrics.Spacing.modalInsets
        let bottomInset = isPlain ? ChromeMetrics.Spacing.s24 : ChromeMetrics.Spacing.s12
        NSLayoutConstraint.activate([
            glass.leadingAnchor.constraint(equalTo: leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            glass.topAnchor.constraint(equalTo: topAnchor),
            glass.bottomAnchor.constraint(equalTo: bottomAnchor),
            column.leadingAnchor.constraint(equalTo: leadingAnchor, constant: insets.left),
            column.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -insets.right),
            column.topAnchor.constraint(equalTo: topAnchor, constant: ChromeMetrics.Spacing.s24),
            column.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -bottomInset),
        ])
        if let link {
            column.addArrangedSubview(link)
            let aligned = isPlain ? headingLabel : column
            link.leadingAnchor.constraint(equalTo: aligned.leadingAnchor).isActive = true
        }
        reapplyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private static func row(_ views: [NSView]) -> NSStackView {
        let row = NSStackView(views: views)
        row.alignment = .centerY
        row.spacing = markGap
        return row
    }

    func reapplyTheme() {
        let chrome = Theme.current.chrome
        mark.contentTintColor = chrome.accent.nsColor
        versionLabel.textColor = chrome.ink(.subtle)
        headingLabel.textColor = chrome.ink(.normal)
    }
}
