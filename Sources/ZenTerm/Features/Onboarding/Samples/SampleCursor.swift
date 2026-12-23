import AppKit
import TerminalKit

// The terminal's cursor over one cell. It covers the text and takes no room in it, so nothing shifts as it blinks.
// As in a real pane, it is filled and blinks with the keyboard, and is hollow and steady without.
final class SampleCursor: NSView, ThemeReapplying {
    private let isFocused: Bool
    private let glyph: SampleText?
    private var isBlinking = false

    init(over character: Character? = nil, isFocused: Bool) {
        self.isFocused = isFocused
        glyph =
            isFocused
            ? character.map { SampleText([[.init(text: String($0), tone: .underCursor)]], wraps: false) } : nil
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        setAccessibilityHidden(true)
        let cell = SampleText.cellSize
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: cell.width), heightAnchor.constraint(equalToConstant: cell.height),
        ])
        if let glyph {
            glyph.setAccessibilityHidden(true)
            glyph.setContentCompressionResistancePriority(.required, for: .horizontal)
            addSubview(glyph)
            NSLayoutConstraint.activate([
                glyph.leadingAnchor.constraint(equalTo: leadingAnchor, constant: -SampleText.inset),
                glyph.topAnchor.constraint(equalTo: topAnchor),
            ])
        }
        reapplyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // Starts over from lit, so a cursor that just moved shows.
    func blink(_ blinks: Bool) {
        isBlinking = blinks && isFocused
        Motion.Sample.stopBlinking(self)
        needsDisplay = true
    }

    // AppKit attaches the layers on the way to the first draw, which drops an animation added before it.
    override func viewWillDraw() {
        super.viewWillDraw()
        if isBlinking, layer?.superlayer != nil { Motion.Sample.blink(self) }
    }

    func reapplyTheme() {
        let color = Theme.current.terminal.cursor.nsColor.cgColor
        layer?.backgroundColor = isFocused ? color : nil
        layer?.borderColor = color
        layer?.borderWidth = isFocused ? 0 : ChromeMetrics.Border.width
    }
}
