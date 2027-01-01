import AppKit
import ZenTermCore

// Drawn over a tab's panes while one is dragged: the mark of the drop under the pointer, and a dim over the pane in
// hand.
final class PaneDropOverlay: NSView {
    private let area = CardOutlineView()
    private let label = NSTextField(labelWithString: "")
    private let line = InsertionLine()
    private let dim = PaneVeilView()
    private var labelTag: ChromeTooltip?

    var mark: PaneDropMark? {
        didSet { if mark != oldValue { show() } }
    }

    // The frame of the pane in hand, which nothing else is drawn over.
    var dimmed: CGRect? {
        didSet {
            guard dimmed != oldValue else { return }
            dim.frame = backingAlignedRect(dimmed ?? .zero, options: .alignAllEdgesNearest)
            dim.setRaised(dimmed != nil, animated: true)
        }
    }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        let chrome = Theme.current.chrome
        area.edgeWidth = ChromeMetrics.Border.paneFocus
        area.layer?.opacity = 0
        label.font = ChromeType.font(.small, weight: .medium)
        label.textColor = chrome.ink(.normal)
        label.makeSingleLine()
        label.lineBreakMode = .byTruncatingTail
        label.alignment = .center
        area.addSubview(label)
        dim.color = chrome.background.nsColor
        dim.layer?.cornerRadius = ChromeMetrics.Radius.surface
        for view in [dim, area, line] { addSubview(view) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }

    // Over every pane for the length of a drag, so taking a hit would swallow the drag's own events.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func show() {
        labelTag?.dismiss()
        labelTag = nil
        guard let mark else {
            Motion.fade(area, to: 0)
            Motion.fade(line, to: 0)
            return
        }
        let chrome = Theme.current.chrome
        let role = mark.tone == .takes ? chrome.accent : chrome.destructive
        let frame = backingAlignedRect(mark.rect, options: .alignAllEdgesNearest)
        var isLine = false
        var holdsLabel = false
        switch mark.shape {
        case .line:
            isLine = true
            line.color = role.nsColor
            line.frame = frame
        case .area, .bar:
            if case .area = mark.shape { holdsLabel = mark.label != nil }
            area.fill = chrome.tint(role, alpha: ChromeTheme.badgeTint)
            area.edge = role.nsColor
            area.frame = frame
            area.corners = CardCorners.of(area)
        }
        label.isHidden = !holdsLabel
        if holdsLabel { layOutLabel(mark.label ?? "") }
        Motion.fade(area, to: isLine ? 0 : 1)
        Motion.fade(line, to: isLine ? 1 : 0)
        if !holdsLabel, let text = mark.label { showTag(text, for: mark) }
    }

    private func layOutLabel(_ text: String) {
        label.stringValue = text
        let inset = ChromeMetrics.Spacing.s16
        let height = label.intrinsicContentSize.height
        label.frame = NSRect(
            x: inset, y: (area.bounds.height - height) / 2, width: max(area.bounds.width - 2 * inset, 0),
            height: height)
    }

    // Measured with autoresizing off: a 0x0 autoresizing frame conflicts with the card's own constraints.
    private func showTag(_ text: String, for mark: PaneDropMark) {
        let tag = ChromeTooltip(label: text, shortcut: nil, tone: mark.tone == .takes ? .takes : .refused)
        tag.translatesAutoresizingMaskIntoConstraints = false
        addSubview(tag)
        tag.layoutSubtreeIfNeeded()
        tag.translatesAutoresizingMaskIntoConstraints = true
        guard let frame = mark.tagFrame(of: tag.fittingSize, in: bounds) else { return tag.removeFromSuperview() }
        tag.frame = backingAlignedRect(frame, options: .alignAllEdgesNearest)
        tag.layer?.opacity = 0
        Motion.fade(tag, to: 1)
        labelTag = tag
    }
}
