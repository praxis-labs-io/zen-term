import AppKit
import ZenTermCore

protocol ModalOverlay: NSView {
    func focusInitialResponder()
    func animateIn()
    func animateOut(completion: @escaping () -> Void)
    func windowWillTearDown()
    var isShowingOverlaidCard: Bool { get }
    func handle(_ chord: KeyAction) -> Bool
    func owns(_ chord: KeyChord) -> Bool
}

extension ModalOverlay {
    var isShowingOverlaidCard: Bool { false }
    func windowWillTearDown() {}
    func handle(_ chord: KeyAction) -> Bool { false }
    func owns(_ chord: KeyChord) -> Bool { false }
}

/// Swallows clicks so a tap on the card doesn't reach the dismissing backdrop.
final class CardView: ShadowCardView {
    override func viewWillDraw() {
        super.viewWillDraw()
        (window as? HostWindow)?.paneFlights.willDraw(self)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window { (window as? HostWindow)?.paneFlights.cancel(containing: self) }
        super.viewWillMove(toWindow: newWindow)
    }

    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}
    override func rightMouseUp(with event: NSEvent) {}
}

enum CardChrome {
    static func fill(_ tier: FloatShadow.Tier) -> NSColor { Theme.current.chrome.raised(tier) }

    static func apply(
        to card: NSView, cornerRadius: CGFloat = ChromeMetrics.Radius.surface, tier: FloatShadow.Tier = .modal
    ) {
        applyEdge(to: card, cornerRadius: cornerRadius)
        card.layer?.backgroundColor = fill(tier).cgColor
        FloatShadow.apply(tier, to: card)
    }

    /// Leaves fill and shadow to the host: an opaque fill cancels `background-alpha`, and CA fills `shadowPath`.
    static func applyTerminalHost(to card: NSView, cornerRadius: CGFloat) {
        applyEdge(to: card, cornerRadius: cornerRadius)
        card.layer?.masksToBounds = false
    }

    static func reapplyTheme(to card: NSView, tier: FloatShadow.Tier = .modal) {
        card.layer?.backgroundColor = fill(tier).cgColor
        card.layer?.borderColor = FloatShadow.edge.cgColor
        FloatShadow.apply(tier, to: card)
    }

    static func reapplyEdge(to card: NSView) {
        card.layer?.borderWidth = ChromeMetrics.Border.width
        card.layer?.borderColor = FloatShadow.edge.cgColor
    }

    private static func applyEdge(to card: NSView, cornerRadius: CGFloat) {
        card.wantsLayer = true
        card.layer?.cornerRadius = cornerRadius
        reapplyEdge(to: card)
    }
}

struct DismissGate {
    private(set) var isDismissing = false

    mutating func begin() -> Bool {
        guard !isDismissing else { return false }
        isDismissing = true
        return true
    }
}

/// Popovers close in their own `keyDown`: `performKeyEquivalent` never sees a bare Esc while one holds focus.
enum ModalEscape {
    /// Declines during spring-out and IME composition, so Esc reaches the replacement card or the marked text.
    static func handle(_ event: NSEvent, in window: NSWindow?, dismissing: Bool, close: () -> Void)
        -> Bool
    {
        guard KeyboardFocus.key(for: event) == .escape else { return false }
        guard !dismissing else { return false }
        if let editor = window?.firstResponder as? NSTextView, editor.hasMarkedText() { return false }
        close()
        return true
    }
}

final class BackdropView: NSView {
    private let onClick: () -> Void
    init(onClick: @escaping () -> Void) {
        self.onClick = onClick
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
    override func mouseDown(with event: NSEvent) { onClick() }

    // The pane underneath claims the whole canvas for its I-beam, and a cursor rect is not occluded by being covered.
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
}

/// Flipped so a scroll view opens at the top rather than the bottom.
final class FlippedView: NSView { override var isFlipped: Bool { true } }
