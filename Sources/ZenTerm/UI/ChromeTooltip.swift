import AppKit

final class ChromeTooltip: HoverCardView {
    enum Style {
        case line
        case paragraph
        case title
    }

    // `.takes` and `.refused` mark a tooltip as part of a drop: an accent fill, or a destructive one.
    enum Tone {
        case card
        case takes
        case refused
    }

    // Exposed so copy can be measured against the real wrap budget.
    static let paragraphMaxWidth: CGFloat = 236

    private let labelField: NSTextField

    init(
        label: String, shortcut: String?, style: Style = .line, process: ProcessIcon? = nil,
        detail: String? = nil, tone: Tone = .card
    ) {
        labelField =
            switch style {
            case .line: Self.makeLabel(label)
            case .paragraph: Self.makeParagraphLabel(label)
            case .title: Self.makeTitleLabel(label)
            }
        super.init(frame: .zero)
        if style == .title || tone != .card { layer?.cornerRadius = ChromeMetrics.Radius.control }
        var views: [NSView] = [labelField]
        var leadingInset = ChromeMetrics.Spacing.controlInset
        if let process {
            views.insert(IconBadge(process: process, size: .small), at: 0)
            leadingInset = ChromeMetrics.Spacing.s4
        }
        if let detail { views.append(Self.makeDetailLabel(detail)) }
        var trailingInset = ChromeMetrics.Spacing.controlInset
        if let shortcut, !shortcut.isEmpty {
            views.append(KeycapView(shortcut: shortcut))
            trailingInset = ChromeMetrics.Spacing.s4
        }
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = ChromeMetrics.Spacing.s6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: leadingInset),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -trailingInset),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: ChromeMetrics.Spacing.s4),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -ChromeMetrics.Spacing.s4),
        ])
        apply(tone)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func apply(_ tone: Tone) {
        let chrome = Theme.current.chrome
        switch tone {
        case .card: break
        case .takes:
            layer?.backgroundColor = chrome.accent.nsColor.cgColor
            layer?.borderColor = chrome.accent.nsColor.cgColor
            labelField.textColor = chrome.onAccent.nsColor
        case .refused:
            let tint = chrome.tint(chrome.destructive, alpha: ChromeTheme.badgeTint)
            layer?.backgroundColor = ChromeTheme.surface(tint: tint, over: CardChrome.fill(.overlay)).cgColor
            layer?.borderColor = chrome.destructive.nsColor.cgColor
        }
    }

    private static func makeParagraphLabel(_ text: String) -> NSTextField {
        let label = makeLabel(text)
        label.usesSingleLineMode = false
        label.maximumNumberOfLines = 0
        label.lineBreakMode = .byWordWrapping
        label.cell?.truncatesLastVisibleLine = false
        label.preferredMaxLayoutWidth = paragraphMaxWidth
        label.widthAnchor.constraint(lessThanOrEqualToConstant: paragraphMaxWidth).isActive = true
        return label
    }

    private static func makeDetailLabel(_ text: String) -> NSTextField {
        let label = makeTitleLabel(text)
        label.font = ChromeType.font(.caption)
        label.textColor = Theme.current.chrome.ink(.muted)
        label.lineBreakMode = .byTruncatingHead
        return label
    }

    private static func makeTitleLabel(_ text: String) -> NSTextField {
        let label = makeLabel(text)
        label.makeSingleLine()
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.widthAnchor.constraint(lessThanOrEqualToConstant: ChromeMetrics.ControlWidth.paneTitleMax).isActive = true
        return label
    }
}
