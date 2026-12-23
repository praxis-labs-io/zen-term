import AppKit

// What follows the pointer through a drag: the chip and the title of the pane, tab or workspace in hand.
final class DragPill: HoverCardView {
    struct Content: Equatable {
        var process: ProcessIcon?
        var title: String
    }

    init(_ content: Content) {
        super.init(frame: .zero)
        let label = Self.makeLabel(content.title)
        label.makeSingleLine()
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.widthAnchor.constraint(lessThanOrEqualToConstant: ChromeMetrics.ControlWidth.paneTitleMax).isActive = true
        var views: [NSView] = [label]
        if let process = content.process { views.insert(IconBadge(process: process, size: .small), at: 0) }
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = ChromeMetrics.Spacing.s6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        let leading = content.process == nil ? ChromeMetrics.Spacing.controlInset : ChromeMetrics.Spacing.s4
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: leading),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -ChromeMetrics.Spacing.controlInset),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: ChromeMetrics.Spacing.s4),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -ChromeMetrics.Spacing.s4),
        ])
        layer?.opacity = 0
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layout() {
        layer?.cornerRadius = ChromeMetrics.Radius.capsule(bounds.height)
        super.layout()
    }

    // Below and right of the pointer, clear of the cursor, in a view measured from its top left. It crosses to the
    // other side of the pointer at an edge of `bounds`, so it stays whole and never sits under the pointer.
    static func frame(of size: CGSize, at pointer: CGPoint, in bounds: CGRect) -> CGRect {
        var origin = CGPoint(x: pointer.x + offset.width, y: pointer.y + offset.height)
        if origin.x + size.width > bounds.maxX - margin { origin.x = pointer.x - offset.width - size.width }
        if origin.y + size.height > bounds.maxY - margin { origin.y = pointer.y - offset.height - size.height }
        origin.x = max(bounds.minX + margin, origin.x)
        origin.y = max(bounds.minY + margin, origin.y)
        return CGRect(origin: origin, size: size)
    }

    private static let offset = CGSize(width: ChromeMetrics.Spacing.s12, height: ChromeMetrics.Spacing.s16)
    private static let margin = ChromeMetrics.Spacing.s4
}
