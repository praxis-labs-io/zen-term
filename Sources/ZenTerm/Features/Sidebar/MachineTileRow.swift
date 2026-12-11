import AppKit

// The sidebar's machines as one row of tiles under the window buttons. Choosing a tile shows that machine below.
final class MachineTileRow: NSView, ThemeReapplying {
    static let allTitle = "All"

    enum Choice: Hashable {
        case all
        // Nil is this Mac.
        case machine(String?)
    }

    struct Tile: Equatable {
        let choice: Choice
        let name: String
        let signature: String
        let badge: StateDot.State?
        let isOffline: Bool
    }

    private let scroll = FadingScrollView(axis: .horizontal)
    private let strip = FlippedView()
    private let currentName = NSTextField(labelWithString: "")
    private var views: [MachineTileView] = []
    private var current: Int?
    private var heightPin: NSLayoutConstraint?
    private var laidOutCurrent: Int?
    var onSelect: (Choice) -> Void = { _ in }

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        scroll.verticalScrollElasticity = .none
        scroll.horizontalScrollElasticity = .none
        scroll.documentView = strip
        scroll.translatesAutoresizingMaskIntoConstraints = false
        strip.translatesAutoresizingMaskIntoConstraints = true
        currentName.font = MachineTileView.nameFont
        currentName.alignment = .center
        currentName.lineBreakMode = .byTruncatingTail
        currentName.maximumNumberOfLines = 1
        currentName.translatesAutoresizingMaskIntoConstraints = true
        strip.addSubview(currentName)
        addSubview(scroll)
        let heightPin = heightAnchor.constraint(equalToConstant: 0)
        self.heightPin = heightPin
        NSLayoutConstraint.activate([
            heightPin,
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        reapplyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // One machine needs no row, so the sidebar reads as it did before machines.
    func render(_ tiles: [Tile], current: Choice) {
        isHidden = tiles.count < 2
        let byChoice = Dictionary(views.map { ($0.tile.choice, $0) }) { first, _ in first }
        for view in views where !tiles.contains(where: { $0.choice == view.tile.choice }) {
            view.removeFromSuperview()
        }
        views = tiles.map { tile in
            let view =
                byChoice[tile.choice]
                ?? MachineTileView(tile) { [weak self] in self?.onSelect(tile.choice) }
            if view.superview == nil { strip.addSubview(view) }
            view.apply(tile)
            return view
        }
        self.current = tiles.firstIndex { $0.choice == current }
        currentName.stringValue = self.current.map { tiles[$0].name } ?? ""
        for (index, view) in views.enumerated() { view.isCurrent = index == self.current }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let layout = MachineTileLayout.make(
            count: isHidden ? 0 : views.count, current: current, width: bounds.width,
            nameWidth: ceil(currentName.cell?.cellSize.width ?? 0), nameHeight: MachineTileView.nameHeight)
        let switched = laidOutCurrent != nil && laidOutCurrent != current && window != nil
        laidOutCurrent = current
        if heightPin?.constant != layout.height { heightPin?.constant = layout.height }
        strip.frame = NSRect(x: 0, y: 0, width: max(layout.contentWidth, bounds.width), height: layout.height)
        let place = { [self] in
            for (view, tile) in zip(views, layout.tiles) {
                (switched ? view.animator() : view).frame = tile.frame
                view.showsName = layout.mode == .named
                view.place(emblemSide: tile.emblemSide, emblemBand: tile.emblemBand)
            }
            currentName.isHidden = layout.nameFrame == nil
            if let frame = layout.nameFrame { (switched ? currentName.animator() : currentName).frame = frame }
        }
        if switched, !Motion.isReduceMotionEnabled() {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = Motion.fadeDuration
                context.timingFunction = Motion.easeOutTiming
                place()
            }
        } else {
            place()
        }
        if layout.mode == .scrolling { revealCurrent(layout) }
    }

    // Keeps the current tile and one neighbour on each side in view, so the next step is always visible.
    private func revealCurrent(_ layout: MachineTileLayout) {
        guard let current else { return }
        let first = layout.tiles[max(0, current - 1)].frame
        let last = layout.tiles[min(layout.tiles.count - 1, current + 1)].frame
        strip.scrollToVisible(first.union(last))
    }

    func reapplyTheme() {
        currentName.textColor = Theme.current.chrome.ink(.normal)
    }

    var tilesForTesting: [MachineTileView] { views }
    var currentNameForTesting: String? { currentName.isHidden ? nil : currentName.stringValue }
}
