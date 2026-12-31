import AppKit

// A wrapping label that breaks its text into lines of similar width, never truncating.
final class BalancedLabel: NSTextField {
    var wrapWidth: CGFloat {
        didSet { if wrapWidth != oldValue { invalidateIntrinsicContentSize() } }
    }

    override var stringValue: String {
        didSet { invalidateIntrinsicContentSize() }
    }

    override var attributedStringValue: NSAttributedString {
        didSet { invalidateIntrinsicContentSize() }
    }

    override var font: NSFont? {
        didSet { invalidateIntrinsicContentSize() }
    }

    init(font: NSFont, wrapWidth: CGFloat, alignment: NSTextAlignment = .center) {
        self.wrapWidth = wrapWidth
        super.init(frame: .zero)
        isEditable = false
        isSelectable = false
        isBordered = false
        drawsBackground = false
        self.alignment = alignment
        lineBreakMode = .byWordWrapping
        maximumNumberOfLines = 0
        self.font = font
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var intrinsicContentSize: NSSize {
        guard !stringValue.isEmpty, wrapWidth > 0 else { return .zero }
        let width = narrowestWidthKeepingLineCount()
        return NSSize(width: width, height: height(at: width))
    }

    private func narrowestWidthKeepingLineCount() -> CGFloat {
        let widest = wrapWidth.rounded(.down)
        let lineCountHeight = height(at: widest)
        var fits = widest
        var tooNarrow: CGFloat = 0
        while fits - tooNarrow > 1 {
            let middle = ((fits + tooNarrow) / 2).rounded(.down)
            if height(at: middle) <= lineCountHeight { fits = middle } else { tooNarrow = middle }
        }
        return fits
    }

    private func height(at width: CGFloat) -> CGFloat {
        guard let cell else { return 0 }
        return cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude)).height
            .rounded(.up)
    }
}
