import AppKit

// Holds a hidden page in a window so WebKit animates it. It is empty and clear, so the page draws nowhere and gets no
// pointer, key or VoiceOver.
final class PageAnimationHost: NSView {
    init() {
        super.init(frame: .zero)
        clipsToBounds = true
        alphaValue = 0
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func performKeyEquivalent(with event: NSEvent) -> Bool { false }
    override func accessibilityChildren() -> [Any]? { [] }
}
