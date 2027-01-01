import AppKit
import AppLog
import ZenTermCore

// The update's entry point above the sidebar footer: a click anywhere on it opens the dialog.
final class UpdateCardView: ControlView, ThemeReapplying {
    private(set) var entry: UpdateEntryPoint
    var onArrowUp: () -> Void = {}
    var onEscape: () -> Void = {}
    var onFocusChanged: () -> Void = {}

    private let onOpen: () -> Void
    private let chrome = ShadowCardView()
    private let glass = LitGlassView()
    private let mark = GlyphView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let action: ShowcaseAction
    private var isPressed = false

    init(entry: UpdateEntryPoint, onOpen: @escaping () -> Void) {
        self.entry = entry
        let open = {
            Log.info("update card opened", category: .update)
            onOpen()
        }
        self.onOpen = open
        action = ShowcaseAction(entry.action, size: .sidebar, focusesOnClick: false, onTap: open)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        CardChrome.apply(to: chrome, tier: .float)

        let origami = BrandMark.image("origami")
        origami?.size = NSSize(width: ChromeMetrics.Icon.sm, height: ChromeMetrics.Icon.sm)
        mark.image = origami
        titleLabel.font = ChromeType.font(.small, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for spoken in [mark, titleLabel] { spoken.setAccessibilityElement(false) }

        let headline = NSStackView(views: [mark, titleLabel])
        headline.alignment = .centerY
        headline.spacing = ChromeMetrics.Spacing.s8
        fill(self, with: chrome)
        fill(chrome, with: glass)
        for view in [headline, action] {
            view.translatesAutoresizingMaskIntoConstraints = false
            glass.addSubview(view)
        }
        let inset = ChromeMetrics.Spacing.s12
        NSLayoutConstraint.activate([
            headline.topAnchor.constraint(equalTo: glass.topAnchor, constant: inset),
            headline.centerXAnchor.constraint(equalTo: glass.centerXAnchor),
            headline.leadingAnchor.constraint(greaterThanOrEqualTo: glass.leadingAnchor, constant: inset),
            action.topAnchor.constraint(equalTo: headline.bottomAnchor, constant: ChromeMetrics.Spacing.s10),
            action.leadingAnchor.constraint(equalTo: glass.leadingAnchor, constant: inset),
            action.trailingAnchor.constraint(equalTo: glass.trailingAnchor, constant: -inset),
            action.bottomAnchor.constraint(equalTo: glass.bottomAnchor, constant: -inset),
        ])
        action.onFocusChanged = { [weak self] in self?.onFocusChanged() }
        render()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func update(to newEntry: UpdateEntryPoint) {
        guard newEntry != entry else { return }
        entry = newEntry
        render()
    }

    private func fill(_ host: NSView, with view: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            view.topAnchor.constraint(equalTo: host.topAnchor),
            view.bottomAnchor.constraint(equalTo: host.bottomAnchor),
        ])
    }

    private func render() {
        titleLabel.stringValue = entry.title
        action.title = entry.action
        action.setAccessibilityLabel(entry.accessibilityLabel)
        recolor()
    }

    private func recolor() {
        let theme = Theme.current.chrome
        titleLabel.textColor = theme.ink(.normal)
        mark.contentTintColor = (entry.isCritical ? theme.warning : theme.accent).nsColor
    }

    func reapplyTheme() {
        CardChrome.reapplyTheme(to: chrome, tier: .float)
        recolor()
    }

    override func hoverDidChange() {
        guard let layer = chrome.layer else { return }
        let edge = showsHover ? Theme.current.chrome.structural(.divider) : FloatShadow.edge
        Motion.ease(layer, keyPath: "borderColor", to: edge.cgColor)
    }

    var holdsKeyboardFocus: Bool { KeyboardFocus.isFocused(action, in: window) }

    func takeKeyboardFocus() { action.takeKeyboardFocus() }

    // The card is clicked by its text and mark too. Left to themselves they would move the window.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return hit.isDescendant(of: action) ? hit : self
    }

    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) { isPressed = true }

    override func mouseUp(with event: NSEvent) {
        guard isPressed else { return }
        isPressed = false
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onOpen() }
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override func keyDown(with event: NSEvent) {
        switch KeyboardFocus.key(for: event) {
        case .up: onArrowUp()
        case .escape: onEscape()
        case .down, .left, .right, .tab: return
        default: super.keyDown(with: event)
        }
    }
}
