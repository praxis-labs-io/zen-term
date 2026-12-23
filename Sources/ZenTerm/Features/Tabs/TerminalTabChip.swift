import AppKit
import TabKit

final class TerminalTabChip: TabChip {
    let id: TabID
    private var tabIndex: Int
    private let onClick: () -> Void
    private let onClose: () -> Void
    private let onDoubleClick: () -> Void
    private let directory: () -> URL?
    let dragHandle = DragHandle()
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
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func update(index: Int, title: String, isCurrent: Bool, indicator: Indicator?, process: ProcessIcon?) {
        tabIndex = index
        apply(title: title, isCurrent: isCurrent, isClosable: true, indicator: indicator, process: process)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { tooltip.hide(from: self) }
    }

    override func hoverDidChange() {
        super.hoverDidChange()
        guard showsHover, let path = directoryLabel else { return tooltip.hide(from: self) }
        tooltip.label = path
        tooltip.show(from: self)
    }

    private var directoryLabel: String? { directory().map { PathDisplay.abbreviatingHome($0.path) } }

    override func mouseDown(with event: NSEvent) {
        tooltip.hide(from: self)
        if isSecondClickOfOwnPair(event) {
            onDoubleClick()
        } else {
            onClick()
            dragHandle.press(event, in: window)
        }
    }

    // A press on the tab bar around the chips moves the window.
    override var mouseDownCanMoveWindow: Bool { false }

    override func otherMouseDown(with event: NSEvent) {
        if Self.closesOn(mouseButton: event.buttonNumber) { onClose() }
    }
}
