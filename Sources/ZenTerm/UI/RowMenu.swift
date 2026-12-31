import AppKit
import ZenTermCore

final class RowMenu {
    struct Item {
        enum Shortcut: Equatable {
            case command(KeyAction)
            // The key equivalent of the main menu item that sends this action.
            case mainMenu(Selector)
            case returnKey
            case tab

            func isTyped(by event: NSEvent, boundTo command: KeyAction?) -> Bool {
                switch self {
                case .command(let shown): shown == command
                case .mainMenu(let action):
                    MenuShortcuts.chord(running: action).map { $0 == KeyChord(event: event) } ?? false
                case .returnKey: KeyboardFocus.isReturn(event)
                case .tab: KeyboardFocus.isUnmodified(event) && KeyboardFocus.key(for: event) == .tab(shift: false)
                }
            }
        }

        let title: String
        let shortcut: Shortcut?
        var isDestructive = false
        let run: () -> Void
    }

    static let returnKey = "⏎"
    static let tabKey = "⇥"
    private static let rowHeight: CGFloat = ChromeMetrics.Height.control

    static func content(_ item: Item) -> ListRow.Content {
        let shortcut =
            switch item.shortcut {
            case .command(let chord): CommandCatalog.spec(for: chord).shortcut
            case .mainMenu(let action): MenuShortcuts.chord(running: action)?.displayGlyph ?? ""
            case .returnKey: returnKey
            case .tab: tabKey
            case nil: ""
            }
        return ListRow.Content(
            title: item.title, trailing: shortcut.isEmpty ? nil : .keycap(shortcut), isDestructive: item.isDestructive)
    }

    // The open menu that holds the keyboard. `KeyInterceptor` asks it before a chord, a mode or a pane.
    private static weak var keyHolder: RowMenu?

    static func takesKey(_ event: NSEvent, boundTo command: KeyAction?) -> Bool {
        keyHolder?.takes(event, boundTo: command) ?? false
    }

    // A card over the whole window takes the keyboard from a menu under it.
    static func closeCovered(in window: NSWindow) {
        guard let menu = keyHolder, menu.anchor?.window === window else { return }
        menu.close()
    }

    // A palette's search field keeps the keyboard and drives its own menu.
    private let takesKeyboard: Bool
    private var popover: ListPopover?
    private(set) weak var anchor: NSView?
    private var anchorWatch: WindowExitWatch?
    private var itemViews: [ListRow] = []
    private var itemShortcuts: [Item.Shortcut?] = []
    private var highlighted: Int?

    init(takesKeyboard: Bool = true) { self.takesKeyboard = takesKeyboard }

    var isOpen: Bool { popover?.isOpen == true }

    var onOpenChanged: ((Bool) -> Void)?
    // Not `isOpen`: ListPopover's own close clears the card before calling back, so by then the menu reads shut.
    private var hasIssuedCover = false

    func open(
        _ groups: [[Item]], titled title: String? = nil, from anchor: NSView,
        placement: ListPopover.Placement = .besideAnchor, highlightingFirst: Bool = false
    ) {
        close()
        if takesKeyboard { Self.keyHolder?.close() }
        let groups = groups.filter { !$0.isEmpty }
        guard !groups.isEmpty, anchor.window != nil else { return }
        let popover = ListPopover(anchor: anchor, placement: placement)
        popover.onSelfClose = { [weak self] in self?.close() }
        var rows = title.map { [ListPopover.Row.header($0)] } ?? []
        for (index, group) in groups.enumerated() {
            if index > 0 { rows.append(.separator()) }
            let views = group.map { item in
                ListRow(Self.content(item)) { [weak self] in
                    self?.close()
                    item.run()
                }
            }
            for (offset, view) in views.enumerated() {
                let index = itemViews.count + offset
                view.onPointerEnter = { [weak self] in self?.highlight(index) }
            }
            itemViews += views
            itemShortcuts += group.map(\.shortcut)
            rows += views.map { ListPopover.Row(view: $0, height: Self.rowHeight) }
        }
        popover.open(rows: rows)
        self.popover = popover
        self.anchor = anchor
        let anchorWatch = WindowExitWatch { [weak self] in self?.close() }
        anchor.addSubview(anchorWatch)
        self.anchorWatch = anchorWatch
        if takesKeyboard { Self.keyHolder = self }
        hasIssuedCover = true
        onOpenChanged?(true)
        if highlightingFirst { moveHighlight(1) }
    }

    func close() {
        let hadCover = hasIssuedCover
        hasIssuedCover = false
        defer { if hadCover { onOpenChanged?(false) } }
        if Self.keyHolder === self { Self.keyHolder = nil }
        popover?.close()
        popover = nil
        anchorWatch?.onExit = nil
        anchorWatch?.removeFromSuperview()
        anchorWatch = nil
        anchor = nil
        itemViews = []
        itemShortcuts = []
        highlighted = nil
    }

    func reposition() { popover?.reposition() }

    func moveHighlight(_ delta: Int) {
        guard isOpen, let next = KeyboardFocus.step(from: highlighted, delta: delta, count: itemViews.count)
        else { return }
        highlight(next)
    }

    // Takes every key typed in its window, the ones it has no use for too, so none acts on the view behind it.
    private func takes(_ event: NSEvent, boundTo command: KeyAction?) -> Bool {
        guard isOpen, let window = anchor?.window, event.windowNumber == window.windowNumber else { return false }
        switch KeyboardFocus.isUnmodified(event) ? KeyboardFocus.key(for: event) : nil {
        case .up: moveHighlight(-1)
        case .down: moveHighlight(1)
        case .escape: close()
        default:
            if event.isARepeat || (KeyboardFocus.isReturn(event) && chooseHighlighted()) { return true }
            itemShortcuts.firstIndex { $0?.isTyped(by: event, boundTo: command) == true }
                .map { itemViews[$0].onChoose() }
        }
        return true
    }

    var highlightedTitle: String? { highlighted.map { itemViews[$0].title } }

    func highlight(titled title: String) {
        itemViews.firstIndex { $0.title == title }.map(highlight)
    }

    private func highlight(_ index: Int) {
        guard isOpen, itemViews.indices.contains(index) else { return }
        highlighted = index
        for (position, row) in itemViews.enumerated() { row.isHighlighted = position == index }
    }

    func chooseHighlighted() -> Bool {
        guard isOpen, let highlighted, itemViews.indices.contains(highlighted) else { return false }
        itemViews[highlighted].onChoose()
        return true
    }
}

// Sits in the anchor, because AppKit tells only the views inside a window that they have left it.
private final class WindowExitWatch: NSView {
    var onExit: (() -> Void)?

    init(onExit: @escaping () -> Void) {
        self.onExit = onExit
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { onExit?() }
    }
}
