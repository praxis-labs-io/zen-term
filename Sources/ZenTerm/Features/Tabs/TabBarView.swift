import AppKit
import TabKit
import ZenTermCore

struct TabBarItem {
    let id: TabID
    let index: Int
    let title: String
    let isActive: Bool
    let indicator: TabChip.Indicator?
    var process: ProcessIcon?
    var isClosable = true
}

// Chips are framed by hand: inside a scroll view an `NSStackView`'s intrinsic width is not authoritative.
final class TabBarView: NSView, ThemeReapplying {
    private let onSelect: (TabID) -> Void
    private let onClose: (TabID) -> Void
    private let onRename: (TabID) -> Void
    private let directory: (TabID) -> URL?

    static let height: CGFloat = ChromeMetrics.Height.lg

    static let leadingInset: CGFloat = ChromeMetrics.Spacing.s12
    private static let chipSpacing: CGFloat = ChromeMetrics.Spacing.s4
    // The floating sidebar keeps its own toggle this far above the card's bottom, matching the docked one's band.
    static let chipBandInset: CGFloat = (height + ChromeMetrics.footerGap) / 2

    // At the top the bar ends at its chips, so the panes' own gutter is the gap below them.
    var position = TabBarPosition.bottom {
        didSet { chipBandCenter?.constant = position == .top ? -TabChip.height / 2 : -Self.chipBandInset }
    }
    private var chipBandCenter: NSLayoutConstraint?

    private let scrollView = FadingScrollView(axis: .horizontal)
    private let docView = NSView()
    // Kept per tab across renders: rebuilding blinked the hovered chip's tooltip on every title poll.
    private(set) var chips: [TerminalTabChip] = []
    private let pill = CALayer()
    private var activeTabID: TabID?
    // A move changes the slot but not the active tab; only this separates it from a title poll.
    private var activeTabIndex: Int?
    private var lastItems: [TabBarItem] = []
    var onDrag: ((TabID, DragHandle.Phase, NSPoint) -> Void)?
    var tabMenu: TabMenu?
    private let rowMenu = RowMenu()

    func menuItems(for id: TabID) -> [[RowMenu.Item]] {
        guard let tabMenu, let item = lastItems.first(where: { $0.id == id }) else { return [] }
        return tabMenu.items(for: id, isActive: item.isActive, isOnlyTab: lastItems.count == 1)
    }

    var isRenaming: Bool { chips.contains(where: \.isRenaming) }

    func beginRename(_ id: TabID, placeholder: String, onFinish: @escaping (String?, Bool) -> Void) {
        guard let chip = chips.first(where: { $0.id == id }) else { return }
        layoutSubtreeIfNeeded()
        scrollView.reveal(chip)
        chip.beginRename(placeholder: placeholder, onFinish: onFinish)
    }

    init(
        onSelect: @escaping (TabID) -> Void,
        onClose: @escaping (TabID) -> Void,
        onRename: @escaping (TabID) -> Void,
        directory: @escaping (TabID) -> URL? = { _ in nil }
    ) {
        self.onSelect = onSelect
        self.onClose = onClose
        self.onRename = onRename
        self.directory = directory
        super.init(frame: .zero)
        wantsLayer = true
        rowMenu.onOpenChanged = { [weak self] _ in self?.refreshHover() }

        docView.wantsLayer = true
        docView.layer?.insertSublayer(pill, at: 0)

        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = false
        scrollView.horizontalScrollElasticity = .allowed
        scrollView.verticalScrollElasticity = .none
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = docView
        addSubview(scrollView)

        let clip = scrollView.contentView
        clip.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(clipBoundsChanged),
            name: NSView.boundsDidChangeNotification, object: clip)

        pill.backgroundColor = Theme.current.chrome.fill(.active).cgColor
        pill.cornerRadius = ChromeMetrics.Radius.control
        pill.anchorPoint = CGPoint(x: 0, y: 0.5)
        pill.zPosition = -1
        pill.isHidden = true

        let chipBandCenter = scrollView.centerYAnchor.constraint(equalTo: bottomAnchor, constant: -Self.chipBandInset)
        self.chipBandCenter = chipBandCenter
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.heightAnchor.constraint(equalToConstant: TabChip.height),
            chipBandCenter,
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit { NotificationCenter.default.removeObserver(self) }

    var chipBandCenterYAnchor: NSLayoutYAxisAnchor { scrollView.centerYAnchor }

    func render(_ items: [TabBarItem]) {
        lastItems = items
        var reusable = Dictionary(uniqueKeysWithValues: chips.map { ($0.id, $0) })
        var next: [TerminalTabChip] = []
        var activeChip: TerminalTabChip?
        for item in items {
            let id = item.id
            let chip =
                reusable.removeValue(forKey: id)
                ?? {
                    let fresh = TerminalTabChip(
                        id: id, index: item.index,
                        onClick: { [weak self] in self?.onSelect(id) },
                        onClose: { [weak self] in self?.onClose(id) },
                        onDoubleClick: { [weak self] in self?.onRename(id) },
                        directory: { [weak self] in self?.directory(id) })
                    fresh.onDrag = { [weak self] in self?.onDrag?(id, $0, $1) }
                    fresh.onSecondaryClick = { [weak self, weak fresh] point in
                        guard let self, let fresh else { return }
                        rowMenu.open(menuItems(for: id), from: fresh, placement: .atPointer(point))
                    }
                    docView.addSubview(fresh)
                    return fresh
                }()
            chip.update(
                index: item.index, title: item.title, isCurrent: item.isActive,
                isClosable: item.isClosable, indicator: item.indicator, process: item.process)
            next.append(chip)
            if item.isActive { activeChip = chip }
        }
        for chip in reusable.values {
            chip.cancelRename()
            chip.removeFromSuperview()
        }
        chips = next
        layoutChips()

        let newActive = items.first(where: \.isActive)?.id
        if let activeChip {
            let selectionChanged = activeTabID != newActive
            let newIndex = items.first(where: \.isActive)?.index
            let slotChanged = activeTabIndex != nil && activeTabIndex != newIndex
            Motion.stretch(pill, to: activeChip.frame, animated: activeTabID != nil && selectionChanged)
            pill.isHidden = false
            if selectionChanged || slotChanged {
                scrollView.reveal(activeChip)
            }
            activeTabIndex = newIndex
        } else {
            pill.isHidden = true
            activeTabIndex = nil
        }
        activeTabID = newActive
        refreshHover()
    }

    func reapplyTheme() {
        pill.backgroundColor = Theme.current.chrome.fill(.active).cgColor
        render(lastItems)
    }

    func chipFrames(in view: NSView) -> [(id: TabID, frame: CGRect)] {
        chips.map { ($0.id, PaneGeometry.flipped($0, in: view)) }
    }

    func carried(_ id: TabID) -> DragTooltip? {
        chips.first { $0.id == id }.map { DragTooltip(process: $0.process, title: $0.title) }
    }

    var chipsForTesting: [TerminalTabChip] { chips }

    var chipLabelsForTesting: [NSAttributedString] { chips.map(\.label.attributedStringValue) }

    var chipTooltipsForTesting: [(label: String?, shortcut: String?)] {
        chips.map { ($0.tooltipLabelForTesting, $0.tooltipShortcutForTesting) }
    }

    override func layout() {
        super.layout()
        layoutChips()
        clampScrollIfContentFits()
    }

    private func layoutChips() {
        let h = scrollView.contentView.bounds.height > 0 ? scrollView.contentView.bounds.height : TabChip.height
        let chipY = (h - TabChip.height) / 2
        var x = Self.leadingInset
        for chip in chips {
            let width = chip.fittingWidth
            chip.frame = CGRect(x: x, y: chipY, width: width, height: TabChip.height)
            x += width + Self.chipSpacing
        }
        let contentWidth = chips.isEmpty ? 0 : x - Self.chipSpacing
        docView.frame = CGRect(x: 0, y: 0, width: contentWidth, height: h)
    }

    private func clampScrollIfContentFits() {
        let clip = scrollView.contentView
        if docView.frame.width <= clip.bounds.width, clip.bounds.origin.x > 0 {
            clip.scroll(to: .zero)
            scrollView.reflectScrolledClipView(clip)
        }
    }

    @objc private func clipBoundsChanged() {
        refreshHover()
    }

    // Per-chip tracking areas miss `mouseExited` when chips scroll under a stationary cursor.
    private func refreshHover() {
        for chip in chips { chip.setHoverSuppressed(rowMenu.isOpen && rowMenu.anchor !== chip) }
        guard let window, window.isKeyWindow else {
            for chip in chips { chip.setHovered(isPinnedHover(chip.id)) }
            return
        }
        let mouse = window.mouseLocationOutsideOfEventStream
        let visible = scrollView.contentView.documentVisibleRect
        for chip in chips {
            let underPointer = chip.frame.intersects(visible) && chip.convert(chip.bounds, to: nil).contains(mouse)
            chip.setHovered(underPointer || isPinnedHover(chip.id))
        }
    }

    #if DEBUG
        private var pinnedHoverForGallery: TabID?

        func forceHoverForGallery(tab: TabID) {
            pinnedHoverForGallery = tab
            refreshHover()
        }
    #endif

    private func isPinnedHover(_ id: TabID) -> Bool {
        #if DEBUG
            return id == pinnedHoverForGallery
        #else
            return false
        #endif
    }
}
