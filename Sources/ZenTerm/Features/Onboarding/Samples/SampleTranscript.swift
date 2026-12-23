import AppKit
import TerminalKit

// The text in an example's pane, drawn in the terminal's font and colors with no program behind it.
final class SampleTranscript: NSView, ThemeReapplying {
    enum Tone { case normal, subtle, prompt, success, pending, cursor }

    struct Span {
        let text: String
        var tone = Tone.normal
    }

    typealias Line = [Span]

    enum Block {
        case request(String)
        case reply(String)
        case output([Line])
    }

    // Clips above the composer, so a conversation too long for its pane never runs into the prompt.
    private let conversation = NSView()
    private var texts: [(label: NSTextField, lines: [Line])] = []
    private var requests: [NSView] = []

    // `composer` is the folder an agent's empty prompt names, below its conversation.
    init(_ blocks: [Block], composer: String? = nil) {
        super.init(frame: .zero)
        conversation.wantsLayer = true
        conversation.layer?.masksToBounds = true
        pin(conversation, in: self)
        conversation.topAnchor.constraint(equalTo: topAnchor).isActive = true
        var above: NSView?
        for block in blocks {
            let view = view(for: block)
            pin(view, in: conversation)
            view.topAnchor.constraint(
                equalTo: above?.bottomAnchor ?? conversation.topAnchor,
                constant: above == nil ? 0 : ChromeMetrics.Spacing.s12
            ).isActive = true
            above = view
        }
        let floor = composer.map { addComposer($0) } ?? bottomAnchor
        conversation.bottomAnchor.constraint(equalTo: floor).isActive = true
        reapplyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // Its labels would otherwise move the window, and the pane around it takes the press.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    static func command(_ text: String) -> Line { [Span(text: "❯ ", tone: .prompt), Span(text: text)] }
    static let waiting: Line = [Span(text: "❯ ", tone: .prompt), Span(text: "█", tone: .cursor)]

    private func view(for block: Block) -> NSView {
        switch block {
        case .request(let text):
            let label = label([Self.command(text)])
            let box = NSView()
            box.wantsLayer = true
            box.layer?.cornerRadius = ChromeMetrics.Radius.control
            box.addSubview(label)
            let gap = ChromeMetrics.Spacing.s8
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: gap),
                label.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -gap),
                label.topAnchor.constraint(equalTo: box.topAnchor, constant: gap),
                label.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -gap),
            ])
            requests.append(box)
            return box
        case .reply(let text):
            return label([[Span(text: "● ", tone: .success), Span(text: text)]])
        case .output(let lines):
            return label(lines)
        }
    }

    private func addComposer(_ path: String) -> NSLayoutYAxisAnchor {
        let top = Divider()
        let prompt = label([Self.waiting])
        let bottom = Divider()
        let place = label([[Span(text: path, tone: .subtle)]])
        for view in [top, prompt, bottom, place] { pin(view, in: self) }
        let gap = ChromeMetrics.Spacing.s6
        NSLayoutConstraint.activate([
            prompt.topAnchor.constraint(equalTo: top.bottomAnchor, constant: gap),
            bottom.topAnchor.constraint(equalTo: prompt.bottomAnchor, constant: gap),
            place.topAnchor.constraint(equalTo: bottom.bottomAnchor, constant: gap),
            place.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        return top.topAnchor
    }

    private func pin(_ view: NSView, in parent: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        parent.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: parent.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: parent.trailingAnchor),
        ])
    }

    private func label(_ lines: [Line]) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: "")
        label.isSelectable = false
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        texts.append((label, lines))
        return label
    }

    func reapplyTheme() {
        for (label, lines) in texts { label.attributedStringValue = Self.text(lines) }
        for box in requests { box.layer?.backgroundColor = Theme.current.chrome.fill(.rest).cgColor }
    }

    private static func text(_ lines: [Line]) -> NSAttributedString {
        let mono = ChromeType.font(.body, face: .mono)
        let font = NSFont(name: Theme.current.terminal.fontName, size: mono.pointSize) ?? mono
        let style = NSMutableParagraphStyle()
        style.lineSpacing = ChromeMetrics.Spacing.s4
        let text = NSMutableAttributedString()
        for (index, line) in lines.enumerated() {
            if index > 0 { text.append(NSAttributedString(string: "\n")) }
            for span in line {
                text.append(NSAttributedString(string: span.text, attributes: [.foregroundColor: color(span.tone)]))
            }
        }
        text.addAttributes([.font: font, .paragraphStyle: style], range: NSRange(location: 0, length: text.length))
        return text
    }

    private static func color(_ tone: Tone) -> NSColor {
        let theme = Theme.current.terminal
        return switch tone {
        case .normal: theme.foreground.nsColor
        case .subtle: Theme.current.chrome.ink(.muted)
        case .prompt, .success: theme.ansi[2].nsColor
        case .pending: theme.ansi[3].nsColor
        case .cursor: theme.cursor.nsColor
        }
    }
}
