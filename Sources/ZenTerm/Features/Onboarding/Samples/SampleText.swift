import AppKit
import TerminalKit

// Lines of terminal text in the theme's font and colors. A line too long for a clipped label ends in an ellipsis.
final class SampleText: NSTextField, ThemeReapplying {
    enum Tone { case normal, strong, subtle, prompt, success, pending, failure, folder, product, place, underCursor }

    struct Span: Equatable {
        let text: String
        var tone = Tone.normal
    }

    typealias Line = [Span]

    // What `NSTextField` keeps on each side of its text.
    static let inset = ChromeMetrics.Spacing.s2

    var lines: [Line] { didSet { reapplyTheme() } }
    private let wraps: Bool

    init(_ lines: [Line], wraps: Bool = true) {
        self.lines = lines
        self.wraps = wraps
        super.init(frame: .zero)
        isEditable = false
        isSelectable = false
        isBezeled = false
        drawsBackground = false
        cell?.wraps = wraps
        cell?.isScrollable = false
        maximumNumberOfLines = wraps ? 0 : lines.count
        translatesAutoresizingMaskIntoConstraints = false
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        reapplyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func reapplyTheme() {
        let font = Self.font
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = Self.cellSize.height
        style.maximumLineHeight = Self.cellSize.height
        style.lineBreakMode = wraps ? .byWordWrapping : .byTruncatingTail
        let text = NSMutableAttributedString()
        for (index, line) in lines.enumerated() {
            if index > 0 { text.append(NSAttributedString(string: "\n", attributes: [.font: font])) }
            for span in line { text.append(Self.styled(span)) }
        }
        text.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: text.length))
        attributedStringValue = text
    }

    static func styled(_ span: Span) -> NSAttributedString {
        let font = font
        let shown = isBold(span.tone) ? NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask) : font
        return NSAttributedString(string: span.text, attributes: [.foregroundColor: color(span.tone), .font: shown])
    }

    private static var font: NSFont {
        let mono = ChromeType.font(.body, face: .mono)
        return NSFont(name: Theme.current.terminal.fontName, size: mono.pointSize) ?? mono
    }

    static var cellSize: NSSize {
        let font = font
        return NSSize(
            width: ("0" as NSString).size(withAttributes: [.font: font]).width,
            height: NSLayoutManager().defaultLineHeight(for: font).rounded(.up))
    }

    private static func isBold(_ tone: Tone) -> Bool {
        switch tone {
        case .strong, .folder, .product: true
        case .normal, .subtle, .prompt, .success, .pending, .failure, .place, .underCursor: false
        }
    }

    private static func color(_ tone: Tone) -> NSColor {
        let theme = Theme.current.terminal
        return switch tone {
        case .normal, .strong: theme.foreground.nsColor
        case .subtle: Theme.current.chrome.ink(.muted)
        case .prompt, .success: theme.ansi[2].nsColor
        case .pending: theme.ansi[3].nsColor
        case .failure: theme.ansi[1].nsColor
        case .folder: theme.ansi[4].nsColor
        case .product: theme.ansi[5].nsColor
        case .place: theme.ansi[6].nsColor
        case .underCursor: theme.background.nsColor
        }
    }
}
