import AppKit

final class NavRow: ListRow {
    enum Variant: Equatable {
        case standard
        case symbol(String)
        case leading(ProcessIcon)
        // Faint keeps the nested indent, which plain .faint drops, so an offline worktree stays under its workspace.
        case nested(ProcessIcon, faint: Bool = false)
        case faint(ProcessIcon)
    }

    var onArrowUp: (() -> Void)?
    var onArrowDown: (() -> Void)?
    var onArrowRepeat: ((Int) -> Void)?
    var onArrowRelease: (() -> Void)?
    var onBacktab: (() -> Void)?
    var onEnterDetail: (() -> Void)?
    var onTab: (() -> Void)?
    var onReturn: (() -> Void)?
    var onEscape: (() -> Void)?
    var onFocusChanged: (() -> Void)?

    var variant: Variant {
        didSet { if variant != oldValue { refreshContent() } }
    }
    private var detail: String?
    private var agentState: AttentionTone?
    private lazy var stateGlyph = AgentStateGlyph(centersMarks: true)
    private let showsDisclosure: Bool
    private(set) var hoverAccessory: NSView?

    override var isCurrent: Bool {
        didSet { if isCurrent != oldValue { refreshContent() } }
    }

    init(
        title: String, variant: Variant = .standard, focusesOnClick: Bool = true,
        showsDisclosure: Bool = false, onActivate: @escaping () -> Void
    ) {
        self.showsDisclosure = showsDisclosure
        self.variant = variant
        super.init(ListRow.Content(title: title), onChoose: onActivate)
        self.focusesOnClick = focusesOnClick
        setAccessibilityRole(.button)
        heightAnchor.constraint(equalToConstant: ChromeMetrics.Height.control).isActive = true
        refreshContent()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func setTitle(_ title: String) {
        var next = content
        next.title = title
        render(next)
    }

    func setDetail(_ detail: String?) {
        self.detail = detail
        refreshContent()
    }

    func setAgentState(_ state: AttentionTone?) {
        guard state != agentState else { return }
        agentState = state
        if let state {
            stateGlyph.show(state)
            stateGlyph.reapplyThemeTree()
        }
        refreshContent()
    }

    func setHoverAccessory(_ accessory: NSView?) {
        guard accessory !== hoverAccessory else { return }
        hoverAccessory = accessory
        refreshContent()
    }

    private var showsHoverAccessory: Bool { showsHover && hoverAccessory != nil }

    private func refreshContent() {
        var shown: [NSView] = []
        if showsHoverAccessory, let hoverAccessory {
            shown.append(hoverAccessory)
        } else if agentState != nil {
            shown.append(stateGlyph)
        }
        var next = variant.content(title: content.title, ink: titleInkLevel)
        next.note = showsHoverAccessory ? nil : detail
        if showsDisclosure { next.trailing = .chevron }
        render(next, accessories: shown)
        tintSymbol()
        let spoken = [detail, agentState?.accessibilityName].compactMap { $0 }.filter { !$0.isEmpty }
        setAccessibilityValue(spoken.isEmpty ? nil : spoken.joined(separator: ", "))
    }

    private var titleInkLevel: ChromeTheme.InkLevel {
        switch variant {
        case .standard, .symbol: return .normal
        case .leading, .nested(_, faint: false): return isCurrent ? .normal : .subtle
        case .faint, .nested(_, faint: true): return .faint
        }
    }

    // The row drags by its text and chip too. Left to themselves they would move the window.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return hitsRenameField(hit) || hoverAccessory.map(hit.isDescendant) == true ? hit : self
    }

    override var mouseDownCanMoveWindow: Bool { false }

    let dragHandle = DragHandle()

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        if isPressed { dragHandle.press(event, in: window) }
    }

    var titleForTesting: String { content.title }

    override func reapplyTheme() {
        if let hoverAccessory, hoverAccessory.superview == nil { hoverAccessory.reapplyThemeTree() }
        if agentState != nil, stateGlyph.superview == nil { stateGlyph.reapplyThemeTree() }
        super.reapplyTheme()
        tintSymbol()
    }

    private func tintSymbol() {
        guard case .symbol = variant, let icon = leadingGlyph as? NSImageView else { return }
        let chrome = Theme.current.chrome
        icon.contentTintColor = isCurrent ? chrome.accent.nsColor : chrome.ink(.subtle)
    }

    override func focusDidChange() {
        super.focusDidChange()
        onFocusChanged?()
    }

    // A click can follow hover in the same turn, before a layout pass would place the accessory it just showed.
    override func hoverDidChange() {
        super.hoverDidChange()
        guard hoverAccessory != nil else { return }
        refreshContent()
        layoutSubtreeIfNeeded()
    }

    // macOS withholds an arrow's keyUp while Command is held, so Command going down may be all a hold's end sends.
    override func flagsChanged(with event: NSEvent) {
        if event.modifierFlags.contains(.command) { onArrowRelease?() }
        super.flagsChanged(with: event)
    }

    override func keyUp(with event: NSEvent) {
        switch KeyboardFocus.key(for: event) {
        case .up, .down: onArrowRelease?()
        default: super.keyUp(with: event)
        }
    }

    override func keyDown(with event: NSEvent) {
        switch KeyboardFocus.key(for: event) {
        case .up where event.isARepeat && onArrowRepeat != nil: onArrowRepeat?(-1)
        case .down where event.isARepeat && onArrowRepeat != nil: onArrowRepeat?(1)
        case .up: onArrowUp?()
        case .tab(shift: true): onBacktab?()
        case .down: onArrowDown?()
        case .right: onEnterDetail?()
        case .tab(shift: false): onTab?() ?? onEnterDetail?()
        case .activate where onReturn != nil && KeyboardFocus.isReturn(event): if !event.isARepeat { onReturn?() }
        case .escape where onEscape != nil && KeyboardFocus.isUnmodified(event): onEscape?()
        default: super.keyDown(with: event)
        }
    }
}

extension NavRow.Variant {
    func content(title: String, ink: ChromeTheme.InkLevel) -> ListRow.Content {
        var content = ListRow.Content(title: title, ink: ink)
        switch self {
        case .leading(let process), .faint(let process):
            content.leading = .process(ink == .faint ? process.faded : process)
        case .nested(let process, _):
            content.leading = .process(ink == .faint ? process.faded : process)
            content.nesting = .underTitle(levels: 1)
        case .symbol(let name):
            content.leading = .symbol(name)
        case .standard:
            break
        }
        return content
    }
}
