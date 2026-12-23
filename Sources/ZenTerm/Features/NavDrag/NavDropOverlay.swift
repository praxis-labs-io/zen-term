import AppKit

// Drawn over the window during a drag: the pill of what is in hand, and in the tab bar and the nav the target that takes
// the drop, the one that refuses it, or the line where a reorder lands.
final class NavDropOverlay: NSView {
    private let target = NSView()
    private let line = InsertionLine()
    private var pill: DragPill?
    private var pillSize = CGSize.zero

    var shown: NavDropPlan.Shown = .nothing {
        didSet { if shown != oldValue { show() } }
    }

    // Measured with autoresizing off: a 0x0 autoresizing frame conflicts with the card's own constraints.
    init(carrying content: DragPill.Content?) {
        super.init(frame: .zero)
        wantsLayer = true
        target.wantsLayer = true
        target.layer?.opacity = 0
        target.layer?.borderColor = NSColor.clear.cgColor
        target.layer?.borderWidth = ChromeMetrics.Border.width
        target.layer?.cornerRadius = ChromeMetrics.Radius.control
        for view in [target, line] { addSubview(view) }
        guard let content else { return }
        let pill = DragPill(content)
        pill.translatesAutoresizingMaskIntoConstraints = false
        addSubview(pill)
        pill.layoutSubtreeIfNeeded()
        pill.translatesAutoresizingMaskIntoConstraints = true
        pillSize = pill.fittingSize
        self.pill = pill
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }

    // Over the whole window for the length of a drag, so taking a hit would swallow a press meant for what is under it.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    // `point` is measured from this view's top left.
    func movePill(to point: CGPoint) {
        guard let pill else { return }
        let frame = DragPill.frame(of: pillSize, at: point, in: bounds)
        pill.frame = backingAlignedRect(frame, options: .alignAllEdgesNearest)
        if pill.layer?.opacity == 0 { Motion.fade(pill, to: 1) }
    }

    private func show() {
        var (marksTarget, inserts) = (false, false)
        let chrome = Theme.current.chrome
        switch shown {
        case .nothing: break
        case .takes(let frame), .refused(let frame):
            let role = shown == .takes(frame) ? chrome.accent : chrome.destructive
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            target.layer?.backgroundColor = chrome.tint(role, alpha: ChromeTheme.badgeTint).cgColor
            target.layer?.borderColor = role.nsColor.cgColor
            CATransaction.commit()
            target.frame = backingAlignedRect(frame, options: .alignAllEdgesNearest)
            marksTarget = true
        case .line(let frame):
            line.frame = backingAlignedRect(frame, options: .alignAllEdgesNearest)
            inserts = true
        }
        Motion.fade(target, to: marksTarget ? 1 : 0)
        Motion.fade(line, to: inserts ? 1 : 0)
    }
}
