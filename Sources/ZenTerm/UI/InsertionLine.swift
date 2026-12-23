import AppKit

// The line that marks where a dragged thing joins a row or a column. It starts clear, and its owner fades it.
final class InsertionLine: NSView {
    static let thickness = ChromeMetrics.Border.paneFocus

    var color: NSColor = Theme.current.chrome.accent.nsColor {
        didSet { layer?.backgroundColor = color.cgColor }
    }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.opacity = 0
        layer?.backgroundColor = color.cgColor
        layer?.cornerRadius = ChromeMetrics.Radius.capsule(Self.thickness)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
