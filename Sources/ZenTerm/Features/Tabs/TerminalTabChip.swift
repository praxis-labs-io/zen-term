import AppKit
import TabKit

final class TerminalTabChip: TabChip {
    let id: TabID
    private var tabIndex: Int
    private let onClick: () -> Void
    private let onClose: () -> Void
    private let onDoubleClick: () -> Void
    private let directory: () -> URL?
    // Handed to the handle itself, since a hold that shows another workspace releases this chip mid-drag.
    var onDrag: ((DragHandle.Phase, NSPoint) -> Void)? {
        didSet {
            dragHandle.onDrag = { [weak self, onDrag] phase, point in
                if phase == .began { self?.press.becameDrag() }
                onDrag?(phase, point)
            }
        }
    }
    let dragHandle = DragHandle()
    private var press = TabChipPress()
    private var renameField: InlineRenameField?

    var isRenaming: Bool { renameField != nil }
    override var showsClose: Bool { super.showsClose && !isRenaming }
    private lazy var tooltip = TooltipHost(label: "") { [weak self] in
        guard let self, self.tabIndex <= 9 else { return nil }
        return CommandCatalog.spec(for: .selectTab(self.tabIndex)).shortcut
    }

    var tooltipLabelForTesting: String? { directoryLabel }
    var tooltipShortcutForTesting: String? { tooltip.shortcutForTesting }

    static func closesOn(mouseButton number: Int) -> Bool { number == 2 }

    init(
        id: TabID, index: Int, onClick: @escaping () -> Void, onClose: @escaping () -> Void,
        onDoubleClick: @escaping () -> Void, directory: @escaping () -> URL?
    ) {
        self.id = id
        tabIndex = index
        self.onClick = onClick
        self.onClose = onClose
        self.onDoubleClick = onDoubleClick
        self.directory = directory
        super.init(closeLabel: "Close tab")
        onCloseButton = { [weak self] in self?.onClose() }
        setAccessibilityElement(true)
        setAccessibilityRole(.radioButton)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func update(
        index: Int, title: String, isCurrent: Bool, isClosable: Bool, indicator: Indicator?, process: ProcessIcon?
    ) {
        tabIndex = index
        apply(title: title, isCurrent: isCurrent, isClosable: isClosable, indicator: indicator, process: process)
        setAccessibilityLabel(title)
        setAccessibilityValue(isCurrent)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        (window as? HostWindow)?.titlebarCoveredViewsChanged()
    }

    override func viewDidMoveToWindow() {
        (window as? HostWindow)?.titlebarCoveredViewsChanged()
        super.viewDidMoveToWindow()
        if window == nil { tooltip.hide(from: self) }
    }

    override func hoverDidChange() {
        super.hoverDidChange()
        guard !isRenaming, showsHover, let path = directoryLabel else { return tooltip.hide(from: self) }
        tooltip.label = path
        tooltip.show(from: self)
    }

    private var directoryLabel: String? { directory().map { PathDisplay.abbreviatingHome($0.path) } }

    override func mouseDown(with event: NSEvent) {
        tooltip.dismiss()
        if event.modifierFlags.contains(.control) { return showMenu(with: event) }
        let isSecond = isSecondClickOfOwnPair(event)
        press.begin(isSecondOfPair: isSecond)
        if isSecond {
            onDoubleClick()
        } else {
            dragHandle.press(event, in: window)
        }
    }

    override func mouseUp(with event: NSEvent) {
        if press.end(inside: bounds.contains(convert(event.locationInWindow, from: nil))) { onClick() }
    }

    override func rightMouseDown(with event: NSEvent) { showMenu(with: event) }

    private func showMenu(with event: NSEvent) {
        tooltip.dismiss()
        guard let menu = menu(for: event) else { return }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(tabMenuItem("Rename Tab", action: #selector(renameFromMenu)))
        menu.addItem(tabMenuItem("Close Tab", action: #selector(closeFromMenu), enabled: isClosable))
        return menu
    }

    private func tabMenuItem(_ title: String, action: Selector, enabled: Bool = true) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.isEnabled = enabled
        return item
    }

    @objc private func renameFromMenu() { onDoubleClick() }
    @objc private func closeFromMenu() { onClose() }

    func beginRename(placeholder: String, onFinish: @escaping (String?, Bool) -> Void) {
        if let renameField { return renameField.focus() }
        tooltip.dismiss()
        let field = InlineRenameField(
            title: title, placeholder: placeholder, font: Self.chipFont, alignment: process == nil ? .center : .left
        ) { [weak self] name, refocus in
            guard let self else { return }
            self.renameField?.removeFromSuperview()
            self.renameField = nil
            self.label.isHidden = false
            self.restyle()
            onFinish(name, refocus)
        }
        renameField = field
        label.isHidden = true
        addSubview(field)
        restyle()
        needsLayout = true
        layoutSubtreeIfNeeded()
        field.focus()
    }

    func cancelRename() { renameField?.cancel() }

    override func layout() {
        super.layout()
        renameField?.frame = label.convert(label.bounds, to: self)
    }

    override func reapplyTheme() {
        super.reapplyTheme()
        renameField?.reapplyTheme()
    }

    override func accessibilityPerformPress() -> Bool {
        onClick()
        return true
    }

    // A press on the tab bar around the chips moves the window.
    override var mouseDownCanMoveWindow: Bool { false }

    override func otherMouseDown(with event: NSEvent) {
        if Self.closesOn(mouseButton: event.buttonNumber) { onClose() }
    }
}
