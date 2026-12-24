import AppKit

// One file in the sample lazygit's list. A click selects it, and the list around it holds the keyboard.
final class LazygitFileRow: ControlView, ThemeReapplying {
    private let line: SampleText.Line
    private let onSelect: () -> Void
    private var isPressed = false

    var isSelected = false { didSet { if isSelected != oldValue { selectionChanged() } } }

    init(_ change: SampleChange, onSelect: @escaping () -> Void) {
        line = [
            .init(text: change.isNew ? "  ?? " : "   M ", tone: .failure), .init(text: change.name),
        ]
        self.onSelect = onSelect
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.radioButton)
        setAccessibilityLabel("\(change.name), \(change.isNew ? "new" : "changed")")
        selectionChanged()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    func reapplyTheme() { selectionChanged() }

    private func selectionChanged() {
        setAccessibilityValue(isSelected)
        restyle()
    }

    override func hoverDidChange() { restyle() }
    override func focusDidChange() { restyle() }

    private func restyle() {
        let blue = Theme.current.terminal.ansi[4]
        snapFill(
            isSelected
                ? Theme.current.chrome.tint(blue, alpha: ChromeTheme.flashTint)
                : showsHover ? Theme.current.chrome.fill(.hover) : .clear)
        showFocusRing(hasKeyboardFocus)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let shown = isSelected ? line.map { SampleText.Span(text: $0.text, tone: .strong) } : line
        LazygitView.draw(shown, column: 0, row: 0, columns: Int(bounds.width / SampleText.cellSize.width))
    }

    override func mouseDown(with event: NSEvent) { isPressed = true }

    override func mouseUp(with event: NSEvent) {
        defer { isPressed = false }
        if isPressed, bounds.contains(convert(event.locationInWindow, from: nil)) { onSelect() }
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override func accessibilityPerformPress() -> Bool {
        onSelect()
        return true
    }
}
