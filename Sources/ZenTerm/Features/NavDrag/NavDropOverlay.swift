import AppKit

// Drawn over the tab bar and the nav during a drag: the target that takes the drop, a dim over one that refuses it, or
// the line where a reorder lands.
final class NavDropOverlay: NSView {
    private let target = NSView()
    private let line = NSView()
    private let dim = PaneVeilView()

    var shown: NavDropPlan.Shown = .nothing {
        didSet { if shown != oldValue { show() } }
    }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        let chrome = Theme.current.chrome
        for view in [target, line] {
            view.wantsLayer = true
            view.layer?.opacity = 0
        }
        target.layer?.backgroundColor = chrome.tint(chrome.accent, alpha: ChromeTheme.badgeTint).cgColor
        target.layer?.borderColor = chrome.accent.nsColor.cgColor
        target.layer?.borderWidth = ChromeMetrics.Border.width
        target.layer?.cornerRadius = ChromeMetrics.Radius.control
        line.layer?.backgroundColor = chrome.accent.nsColor.cgColor
        line.layer?.cornerRadius = ChromeMetrics.Radius.capsule(NavDropPlan.lineWidth)
        dim.color = chrome.background.nsColor
        dim.layer?.cornerRadius = ChromeMetrics.Radius.control
        for view in [dim, target, line] { addSubview(view) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }

    // Over the whole window for the length of a drag, so taking a hit would swallow a press meant for what is under it.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func show() {
        var (takes, inserts, refuses) = (false, false, false)
        switch shown {
        case .nothing: break
        case .takes(let frame):
            target.frame = backingAlignedRect(frame, options: .alignAllEdgesNearest)
            takes = true
        case .line(let frame):
            line.frame = backingAlignedRect(frame, options: .alignAllEdgesNearest)
            inserts = true
        case .refused(let frame):
            dim.frame = backingAlignedRect(frame, options: .alignAllEdgesNearest)
            refuses = true
        }
        Motion.fade(target, to: takes ? 1 : 0)
        Motion.fade(line, to: inserts ? 1 : 0)
        dim.setRaised(refuses, animated: true)
    }
}
