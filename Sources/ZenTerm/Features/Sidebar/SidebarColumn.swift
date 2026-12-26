import AppKit

// Everything a reveal brings on screen: the rows and footer, and the card chrome they float behind.
final class SidebarColumn: ShadowCardView, ThemeReapplying {
    let rows: SidebarView
    let footer: SidebarFooter
    let toggle: IconButton
    // Holds the update card above the toggle; empty, it takes no room.
    private let updateSlot = NSStackView()
    var onOpenUpdate: () -> Void = {}
    private let cardFill = CardOutlineView()
    // Its own view, added last, so the rows and scroller never cover the edge.
    private let cardEdge = CardOutlineView()
    // Every other side moved inward with the card and took the window's gutter along; the top edge stays put.
    private(set) var contentTop: NSLayoutConstraint?
    private(set) var isFloating = false
    private var togglePins: [NSLayoutConstraint] = []

    init(
        onPalette: @escaping () -> Void, onSettings: @escaping () -> Void, onToggle: @escaping () -> Void,
        onActivate: @escaping (SidebarRowID) -> Void, onNewWorktree: @escaping (SidebarRowID) -> Void,
        onRenameWorkspace: @escaping (WorkspaceID) -> Void, onCloseWorkspace: @escaping (WorkspaceID) -> Void,
        onAdd: @escaping () -> Void
    ) {
        rows = SidebarView(
            onSettings: onSettings, onActivate: onActivate, onNewWorktree: onNewWorktree,
            onRenameWorkspace: onRenameWorkspace,
            onCloseWorkspace: onCloseWorkspace, onAdd: onAdd)
        footer = SidebarFooter(onPalette: onPalette)
        toggle = SidebarFooter.button("sidebar.left", "Toggle sidebar", .toggleSidebar, onToggle)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        updateSlot.orientation = .vertical
        updateSlot.translatesAutoresizingMaskIntoConstraints = false
        for outline in [cardFill, cardEdge] {
            outline.translatesAutoresizingMaskIntoConstraints = false
            outline.isHidden = true
        }
        for child in [cardFill, rows, updateSlot, footer, cardEdge] as [NSView] { addSubview(child) }
        let contentTop = rows.topAnchor.constraint(equalTo: topAnchor)
        self.contentTop = contentTop
        NSLayoutConstraint.activate(
            [cardFill, cardEdge].flatMap { outline in
                [
                    outline.leadingAnchor.constraint(equalTo: leadingAnchor),
                    outline.trailingAnchor.constraint(equalTo: trailingAnchor),
                    outline.topAnchor.constraint(equalTo: topAnchor),
                    outline.bottomAnchor.constraint(equalTo: bottomAnchor),
                ]
            })
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: SidebarView.width),
            rows.leadingAnchor.constraint(equalTo: leadingAnchor),
            contentTop,
            rows.bottomAnchor.constraint(equalTo: bottomAnchor),
            footer.centerYAnchor.constraint(equalTo: bottomAnchor, constant: -TabBarView.chipBandInset),
            updateSlot.leadingAnchor.constraint(equalTo: leadingAnchor, constant: SidebarView.padding),
            updateSlot.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -SidebarView.padding),
            updateSlot.bottomAnchor.constraint(equalTo: footer.topAnchor),
        ])
        rows.limitContent(above: updateSlot.topAnchor)
        placeToggle(for: GeneralConfig.current.tabBarPosition)
    }

    // The footer leads with the toggle, or beside a tab bar at the top the toggle sits next to Settings.
    func placeToggle(for position: GeneralConfig.TabBarPosition) {
        NSLayoutConstraint.deactivate(togglePins)
        switch position {
        case .bottom:
            addSubview(toggle, positioned: .below, relativeTo: cardEdge)
            togglePins = [
                toggle.leadingAnchor.constraint(equalTo: leadingAnchor, constant: SidebarFooter.toggleInset),
                toggle.centerYAnchor.constraint(equalTo: footer.centerYAnchor),
                footer.leadingAnchor.constraint(equalTo: toggle.trailingAnchor, constant: SidebarFooter.spacing),
            ]
        case .top:
            togglePins =
                rows.addToWindowButtonStrip(toggle) + [
                    footer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: SidebarFooter.toggleInset)
                ]
        }
        NSLayoutConstraint.activate(togglePins)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // Collapsed the column is an empty frame over the canvas, and a plain NSView would still eat the clicks.
    // Faded out it is the same thing: the rows only hide when the fade lands, a whole slide later.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard layer?.opacity ?? 1 > 0 else { return nil }
        let hit = super.hitTest(point)
        return hit === self && rows.isHidden ? nil : hit
    }

    // The card sits at the window gutter as the panes do, so it takes their corners.
    func setFloating(_ floating: Bool) {
        isFloating = floating
        contentTop?.constant = floatingContentTop
        cardFill.isHidden = !floating
        cardEdge.isHidden = !floating
        rows.wantsLayer = true
        guard floating else {
            rows.layer?.mask = nil
            shadow = nil
            return
        }
        applyCardColors()
        FloatShadow.apply(.float, to: self)
        needsLayout = true
    }

    // The shadow needs an unclipped layer, so the corners are clipped on the content instead.
    override func layout() {
        if isFloating {
            let corners = CardCorners.of(self)
            cardFill.corners = corners
            cardEdge.corners = corners
        }
        super.layout()
        guard isFloating else { return }
        if let layer = rows.layer { cardFill.corners.clip(layer, flipped: rows.isFlipped) }
    }

    // The card's shape, not the layer's one radius, so the shadow follows each corner.
    override func shadowOutline() -> CGPath {
        isFloating ? cardFill.corners.path(in: bounds, flipped: isFlipped) : super.shadowOutline()
    }

    override func setFrameOrigin(_ newOrigin: NSPoint) {
        super.setFrameOrigin(newOrigin)
        needsLayout = true
    }

    private func applyCardColors() {
        cardFill.fill = CardChrome.fill(.float)
        cardEdge.edge = FloatShadow.edge
        cardEdge.edgeWidth = ChromeMetrics.Border.width
    }

    // The fill, edge and shadow would otherwise pop in one frame as the card lands against the window.
    func fadeCard(duration: CFTimeInterval) {
        cardFill.fadeOut(fillTo: Self.fadedFill, duration: duration)
        cardEdge.fadeOut(fillTo: NSColor.clear.cgColor, duration: duration)
        if let layer { Motion.ease(layer, keyPath: "shadowOpacity", to: Float(0), duration: duration) }
    }

    // The card's own fill at zero alpha, so docking fades it out without crossing another color on the way.
    static var fadedFill: CGColor {
        // swiftlint:disable:next raw_alpha - the fill's own color at zero alpha, so the fade crosses no other color
        CardChrome.fill(.float).withAlphaComponent(0).cgColor
    }

    var floatingContentTop: CGFloat { isFloating ? ChromeMetrics.windowGutter : 0 }

    func setContentHidden(_ hidden: Bool) {
        rows.isHidden = hidden
        footer.isHidden = hidden
        updateSlot.isHidden = hidden
    }

    func showUpdateEntry(_ entry: UpdateEntryPoint?) {
        updateSlot.edgeInsets.top = entry == nil ? 0 : SidebarFooter.glyphInset
        updateSlot.edgeInsets.bottom = entry == nil ? 0 : ChromeMetrics.Spacing.s8
        guard let entry else {
            let removesFocus = rows.updateCard?.holdsKeyboardFocus == true
            rows.updateCard?.removeFromSuperview()
            rows.updateCard = nil
            if removesFocus { rows.onLeave?() }
            return
        }
        if let card = rows.updateCard { return card.update(to: entry) }
        let card = UpdateCardView(entry: entry) { [weak self] in self?.onOpenUpdate() }
        updateSlot.addArrangedSubview(card)
        card.widthAnchor.constraint(equalTo: updateSlot.widthAnchor).isActive = true
        rows.updateCard = card
    }

    // Beside a tab bar at the top the window buttons stay put, so the controls crossing them on a slide fade.
    func fadeWindowButtonStrip(appearing: Bool) {
        for button in [toggle, rows.settingsButton] {
            button.layer?.opacity = appearing ? 0 : 1
            Motion.fade(
                button, to: appearing ? 1 : 0, duration: appearing ? Motion.pageSlideDuration : Motion.fadeDuration)
        }
    }

    func settleWindowButtonStrip() {
        for button in [toggle, rows.settingsButton] { button.layer?.opacity = 1 }
    }

    // The window keeps a toggle of its own for the collapsed sidebar, so only one of the two is ever on screen.
    func setToggleHidden(_ hidden: Bool) { toggle.isHidden = hidden }

    func reapplyTheme() {
        guard isFloating else { return }
        applyCardColors()
        FloatShadow.apply(.float, to: self)
    }
}
