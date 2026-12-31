import AppKit

final class StepIdeaView: NSView, ThemeReapplying {
    private typealias Size = ChromeMetrics.StepCards
    private typealias TypeScale = ChromeType.Showcase
    private let idea: StepIdea
    private var message: String
    private let icon = NSImageView()
    private let title = BalancedLabel(font: TypeScale.step, wrapWidth: 0, alignment: .natural)
    private let text = NSTextField(wrappingLabelWithString: "")
    private let purpose = NSTextField(labelWithString: "")
    private let shortcut = NSStackView()
    private(set) lazy var tile = StepCard(.tile, content: icon)

    init(_ idea: StepIdea) {
        self.idea = idea
        message = idea.text
        super.init(frame: .zero)
        icon.image = BrandMark.outline(idea.icon, weight: Size.iconWeight)
        icon.image?.size = NSSize(width: Size.icon, height: Size.icon)
        icon.imageScaling = .scaleNone
        icon.setAccessibilityElement(false)
        text.isSelectable = false
        purpose.font = ChromeType.font(.body)
        purpose.stringValue = idea.shortcut?.does ?? ""
        shortcut.spacing = ChromeMetrics.Spacing.s8
        let words = NSStackView(views: [title, text, shortcut])
        words.orientation = .vertical
        words.alignment = .leading
        words.spacing = ChromeMetrics.Spacing.s12
        words.setCustomSpacing(ChromeMetrics.Spacing.s20, after: text)
        for view in [tile, words] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        let inset = Size.ideaPadding
        NSLayoutConstraint.activate([
            tile.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            tile.topAnchor.constraint(equalTo: topAnchor, constant: inset),
            tile.widthAnchor.constraint(equalToConstant: Size.tile),
            tile.heightAnchor.constraint(equalToConstant: Size.tile),
            words.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            words.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -inset),
            words.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -inset),
        ])
        reapplyTheme()
        reapplyKeymap()
        NotificationCenter.default.addObserver(
            self, selector: #selector(reapplyKeymap), name: .configDidChange, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layout() {
        let room = max(0, bounds.width - 2 * Size.ideaPadding)
        let padding = title.alignmentRectInsets
        title.wrapWidth = room + padding.left + padding.right
        text.preferredMaxLayoutWidth = room
        super.layout()
    }

    func reapplyTheme() {
        let chrome = Theme.current.chrome
        icon.contentTintColor = chrome.accent.nsColor
        purpose.textColor = chrome.ink(.muted)
        title.attributedStringValue = Self.styled(
            idea.title, font: TypeScale.step, tracking: TypeScale.titleTracking,
            line: (TypeScale.step.pointSize * Size.titleLine).rounded(), ink: chrome.ink(.normal))
        renderText()
    }

    func setText(_ message: String) {
        guard self.message != message else { return }
        self.message = message
        renderText()
    }

    private func renderText() {
        text.attributedStringValue = Self.styled(
            message, font: TypeScale.supporting, tracking: TypeScale.actionTracking, line: Size.textLine,
            ink: Theme.current.chrome.ink(.subtle))
    }

    @objc private func reapplyKeymap() {
        let keys = idea.shortcut?.keys
        shortcut.isHidden = keys == nil
        shortcut.setViews(keys.map { [KeycapView(shortcut: $0), purpose] } ?? [], in: .leading)
    }

    private static func styled(
        _ string: String, font: NSFont, tracking: CGFloat, line: CGFloat, ink: NSColor
    ) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = line
        paragraph.maximumLineHeight = line
        return NSAttributedString(
            string: string,
            attributes: [
                .font: font, .kern: font.pointSize * tracking, .foregroundColor: ink, .paragraphStyle: paragraph,
            ])
    }
}
