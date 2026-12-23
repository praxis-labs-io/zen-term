import AppKit

// Drawn over a tab's panes while one is dragged: the frame the pane will take, or a dim over a target that refuses it.
final class PaneDropOverlay: NSView {
    enum Shown: Equatable {
        case nothing
        case preview(CGRect, label: String?)
        case refused(CGRect)
    }

    private let preview = CardOutlineView()
    private let label = NSTextField(labelWithString: "")
    private let dim = PaneVeilView()

    var shown: Shown = .nothing {
        didSet { if shown != oldValue { show() } }
    }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        let chrome = Theme.current.chrome
        preview.fill = chrome.tint(chrome.accent, alpha: ChromeTheme.badgeTint)
        preview.edge = chrome.accent.nsColor
        preview.edgeWidth = ChromeMetrics.Border.paneFocus
        preview.layer?.opacity = 0
        label.font = ChromeType.font(.small, weight: .medium)
        label.textColor = chrome.ink(.normal)
        label.makeSingleLine()
        label.lineBreakMode = .byTruncatingTail
        label.alignment = .center
        preview.addSubview(label)
        dim.color = chrome.background.nsColor
        dim.layer?.cornerRadius = ChromeMetrics.Radius.surface
        addSubview(dim)
        addSubview(preview)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }

    // Over every pane for the length of a drag, so taking a hit would swallow the drag's own events.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func show() {
        switch shown {
        case .nothing:
            Motion.fade(preview, to: 0)
            dim.setRaised(false, animated: true)
        case .preview(let frame, let text):
            dim.setRaised(false, animated: true)
            preview.frame = backingAlignedRect(frame, options: .alignAllEdgesNearest)
            preview.corners = CardCorners.of(preview)
            label.stringValue = text ?? ""
            label.isHidden = text == nil
            let inset = ChromeMetrics.Spacing.s16
            let height = label.intrinsicContentSize.height
            label.frame = NSRect(
                x: inset, y: (preview.bounds.height - height) / 2, width: max(preview.bounds.width - 2 * inset, 0),
                height: height)
            Motion.fade(preview, to: 1)
        case .refused(let frame):
            Motion.fade(preview, to: 0)
            dim.frame = backingAlignedRect(frame, options: .alignAllEdgesNearest)
            dim.setRaised(true, animated: true)
        }
    }
}
