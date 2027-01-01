import AppKit
import ZenTermCore

// The whole-window dim behind a modal that asks for one, at the pane veil.
final class ModalDimView: NSView, ThemeReapplying {
    init() {
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        layer?.opacity = 0
        reapplyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // Clicks belong to the modal's own backdrop, which closes it, not to whatever the dim covers.
    override func mouseDown(with event: NSEvent) {}

    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }

    func show() { Motion.fade(self, to: Float(ChromeTheme.paneVeil)) }

    func hide(then completion: @escaping () -> Void) {
        Motion.fade(self, to: 0, completion: completion)
    }

    func reapplyTheme() {
        layer?.backgroundColor = Theme.current.chrome.background.nsColor.cgColor
    }
}
