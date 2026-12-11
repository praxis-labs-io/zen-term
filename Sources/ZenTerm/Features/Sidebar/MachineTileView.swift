import AppKit

// One machine in the sidebar's tile row: a chip with its kind's glyph, a waiting or done badge, and its name while the row
// has room.
final class MachineTileView: ControlView, ThemeReapplying {
    static let nameFont = ChromeType.font(.caption, weight: .medium)
    static let namedEmblemSide: CGFloat = ChromeMetrics.Height.control
    static let largestEmblemSide: CGFloat = ChromeMetrics.Height.control
    static let emblemInset = ChromeMetrics.Spacing.s4
    static let nameGap = ChromeMetrics.Spacing.s6
    private static let badgeOverhang = ChromeMetrics.Spacing.s2

    private(set) var tile: MachineTileRow.Tile
    private var emblem: IconBadge
    private var emblemSize = IconBadge.Size.regular
    private let name = NSTextField(labelWithString: "")
    private let badge = StateDot()
    private let tooltip: TooltipHost
    private let onSelect: () -> Void
    var isCurrent = false {
        didSet { if isCurrent != oldValue { reapplyTheme() } }
    }
    var showsName = true {
        didSet { name.isHidden = !showsName }
    }

    init(_ tile: MachineTileRow.Tile, onSelect: @escaping () -> Void) {
        self.tile = tile
        self.onSelect = onSelect
        emblem = IconBadge(process: Self.chip(for: tile, isCurrent: false), size: .regular)
        tooltip = TooltipHost(label: tile.name)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = ChromeMetrics.Radius.control
        layer?.cornerCurve = .continuous
        emblem.translatesAutoresizingMaskIntoConstraints = true
        badge.translatesAutoresizingMaskIntoConstraints = true
        name.font = Self.nameFont
        name.alignment = .center
        name.lineBreakMode = .byTruncatingTail
        name.cell?.truncatesLastVisibleLine = true
        name.maximumNumberOfLines = 1
        name.translatesAutoresizingMaskIntoConstraints = true
        for view in [emblem, badge, name] as [NSView] { addSubview(view) }
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        apply(tile)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    static var nameHeight: CGFloat { ceil(nameFont.ascender - nameFont.descender) }

    func apply(_ tile: MachineTileRow.Tile) {
        self.tile = tile
        name.stringValue = tile.name
        tooltip.label = tile.name
        tooltip.relabel(from: self)
        badge.state = tile.badge
        badge.isHidden = tile.badge == nil
        setAccessibilityLabel(tile.name)
        setAccessibilityValue(tile.badge?.accessibilityValue)
        reapplyTheme()
    }

    private static func chip(for tile: MachineTileRow.Tile, isCurrent: Bool) -> ProcessIcon {
        let mark = tile.choice == .all ? "layout-grid" : MachineKind(name: tile.name).mark
        return .machine(tile.name, mark: mark, isCurrent: isCurrent, isOffline: tile.isOffline)
    }

    // The chip sits centered in the tile's top `emblemBand`, regular where `emblemSide` fits one, and the name, when
    // shown, below it.
    func place(emblemSide: CGFloat, emblemBand: CGFloat) {
        let size: IconBadge.Size = emblemSide >= IconBadge.Size.regular.side ? .regular : .medium
        if size != emblemSize {
            let chip = IconBadge(process: Self.chip(for: tile, isCurrent: isCurrent), size: size)
            chip.translatesAutoresizingMaskIntoConstraints = true
            emblem.removeFromSuperview()
            addSubview(chip, positioned: .below, relativeTo: badge)
            emblem = chip
            emblemSize = size
        }
        let emblemSide = size.side
        let emblemY = (emblemBand - emblemSide) / 2
        emblem.frame = NSRect(x: (bounds.width - emblemSide) / 2, y: emblemY, width: emblemSide, height: emblemSide)
        let dot = StateDot.diameter
        badge.frame = NSRect(
            x: emblem.frame.maxX - dot + Self.badgeOverhang, y: emblem.frame.minY - Self.badgeOverhang,
            width: dot, height: dot)
        let nameY = emblemBand
        name.frame = NSRect(
            x: Self.emblemInset, y: nameY, width: max(0, bounds.width - Self.emblemInset * 2), height: Self.nameHeight)
    }

    override var isFlipped: Bool { true }

    func reapplyTheme() {
        let chrome = Theme.current.chrome
        emblem.show(Self.chip(for: tile, isCurrent: isCurrent), animated: false)
        name.textColor = chrome.ink(isCurrent ? .normal : tile.isOffline ? .faint : .muted)
        let fill: NSColor? = showsHover && !isCurrent ? chrome.fill(.hover) : nil
        layer?.backgroundColor = fill?.cgColor
        setAccessibilitySelected(isCurrent)
    }

    override func hoverDidChange() {
        if !showsHover { tooltip.hide(from: self) }
        reapplyTheme()
    }

    override func pointerDidArrive() { tooltip.show(from: self) }

    override func mouseDown(with event: NSEvent) {
        tooltip.hide(from: self)
        onSelect()
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override func accessibilityPerformPress() -> Bool {
        onSelect()
        return true
    }

    var badgeForTesting: StateDot.State? { badge.isHidden ? nil : badge.state }
    var showsNameForTesting: Bool { !name.isHidden }
}
