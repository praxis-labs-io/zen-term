import AppKit

final class ListPopover {
    enum Placement {
        case besideAnchor
        case aboveTrailing(width: CGFloat, inset: CGFloat)
        // In window coordinates, as an event carries it.
        case atPointer(NSPoint)
    }

    struct Row {
        let view: NSView
        let height: CGFloat

        static func separator() -> Row { rule(Divider(), outset: 0) }

        // Crosses the card's padding to both edges, so the sections read as separate lists.
        static func sectionDivider() -> Row { rule(Divider(strength: .divider), outset: ListPopover.inset) }

        private static func rule(_ line: Divider, outset: CGFloat) -> Row {
            let host = NSView()
            host.addSubview(line)
            NSLayoutConstraint.activate([
                line.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: -outset),
                line.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: outset),
                line.centerYAnchor.constraint(equalTo: host.centerYAnchor),
            ])
            return Row(view: host, height: ChromeMetrics.Spacing.s6)
        }

        static func header(_ text: String, inset: CGFloat = ChromeMetrics.Spacing.controlInset) -> Row {
            let label = SectionCaption(text)
            label.maximumNumberOfLines = 1
            label.cell?.truncatesLastVisibleLine = true
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let host = NSView()
            host.translatesAutoresizingMaskIntoConstraints = false
            host.addSubview(label)
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: inset),
                label.trailingAnchor.constraint(lessThanOrEqualTo: host.trailingAnchor, constant: -inset),
                label.centerYAnchor.constraint(equalTo: host.centerYAnchor),
            ])
            return Row(view: host, height: ChromeMetrics.Height.xs)
        }
    }

    private struct Press: Sendable {
        let isKey: Bool
        let isEscape: Bool
        let windowNumber: Int
        let location: NSPoint

        init(_ event: NSEvent) {
            isKey = event.type == .keyDown
            isEscape = isKey && KeyboardFocus.key(for: event) == .escape
            windowNumber = event.windowNumber
            location = event.locationInWindow
        }
    }

    private struct RowsHost {
        let stack: NSStackView
        let scroll: FadingScrollView
        let divider: Divider?
        let headerOnlyBottom: NSLayoutConstraint?
        let dividerTop: NSLayoutConstraint?
        let scrollTop: NSLayoutConstraint?
        let scrollBottom: NSLayoutConstraint
    }

    private weak var anchor: NSView?
    private let placement: Placement
    /// Swallows a click on the anchor: a toggle's own click would reopen the list it just closed.
    private let anchorToggles: Bool
    private let fitsRowsUpTo: CGFloat?
    private let growsToRoom: Bool
    private weak var boundsView: NSView?
    private let boundsInset: CGFloat
    private let maxWidth: CGFloat?
    private let headerView: NSView?
    private let footerView: NSView?
    private var card: PopoverCard?
    private var rowsHost: RowsHost?
    private var shownRows: (rows: [Row], contentHeight: CGFloat)?
    private var lockedAbove: Bool?
    private weak var scroll: FadingScrollView?
    private var resizeObserver: NSObjectProtocol?
    private var dismissObservers: [NSObjectProtocol] = []
    private var monitor: Any?
    private var anchorWatch: WindowExitWatch?

    var onSelfClose: (() -> Void)?
    var absorbsEscape: (() -> Bool)?

    private static let minWidth: CGFloat = 180
    private static let maxPointerWidth: CGFloat = 320
    private static let maxHeight: CGFloat = 500
    // A short window still gives a list this much, where the card may overlap the window's edge.
    private static let minRoom: CGFloat = 260
    private static let inset: CGFloat = ChromeMetrics.Spacing.s6
    private static let rowSpacing: CGFloat = ChromeMetrics.Spacing.s2
    static let gap: CGFloat = ChromeMetrics.Spacing.s4
    static let margin: CGFloat = ChromeMetrics.Spacing.s8
    /// Overlay scrollers draw over content, so without this lane the bar covers the content's trailing edge.
    private static let scrollerGutter: CGFloat = ChromeMetrics.Spacing.s16

    init(
        anchor: NSView, placement: Placement = .besideAnchor, anchorToggles: Bool = false,
        fitsRowsUpTo: CGFloat? = nil, growsToRoom: Bool = false, boundsView: NSView? = nil,
        boundsInset: CGFloat = 0, maxWidth: CGFloat? = nil, headerView: NSView? = nil,
        footerView: NSView? = nil
    ) {
        self.anchor = anchor
        self.placement = placement
        self.anchorToggles = anchorToggles
        self.fitsRowsUpTo = fitsRowsUpTo
        self.growsToRoom = growsToRoom
        self.boundsView = boundsView
        self.boundsInset = boundsInset
        self.maxWidth = maxWidth
        self.headerView = headerView
        self.footerView = footerView
    }

    isolated deinit {
        if let resizeObserver { NotificationCenter.default.removeObserver(resizeObserver) }
        for dismissObserver in dismissObservers { NotificationCenter.default.removeObserver(dismissObserver) }
        if let monitor { NSEvent.removeMonitor(monitor) }
        anchorWatch?.removeFromSuperview()
    }

    var isOpen: Bool { card != nil }
    var cardFrame: NSRect? { card?.frame }
    var cardView: NSView? { card }

    static func boundedHorizontal(
        anchorRect: NSRect, boundsRect: NSRect, maxWidth: CGFloat, containerWidth: CGFloat, inset: CGFloat = 0
    ) -> (x: CGFloat, width: CGFloat) {
        let appliedInset = min(inset, boundsRect.width / 2)
        let left = boundsRect.minX + appliedInset
        let right = boundsRect.maxX - appliedInset
        let width = min(maxWidth, right - left)
        let idealX = anchorRect.midX - width / 2
        let minX = max(0, left)
        let maxX = max(minX, min(right, containerWidth) - width)
        let x = max(minX, min(idealX, maxX))
        return (x, width)
    }

    static func trailingOrigin(
        anchorRect: NSRect, width: CGFloat, containerWidth: CGFloat, inset: CGFloat
    ) -> CGFloat {
        max(Self.margin, min(anchorRect.maxX - inset - width, containerWidth - width - Self.margin))
    }

    static func pointerWidth(widestRow: CGFloat) -> CGFloat {
        min(max(ceil(widestRow) + Self.inset * 2, Self.minWidth), Self.maxPointerWidth)
    }

    // Opens down and to the right of the pointer, and flips to its other side where the window ends first.
    static func pointerOrigin(point: NSPoint, cardSize: NSSize, containerSize: NSSize) -> NSPoint {
        let maxX = containerSize.width - cardSize.width - Self.margin
        let maxY = containerSize.height - cardSize.height - Self.margin
        let x = point.x > maxX ? point.x - cardSize.width : point.x
        let below = point.y - cardSize.height
        let y = below < Self.margin ? point.y : below
        return NSPoint(x: max(Self.margin, min(x, maxX)), y: max(Self.margin, min(y, maxY)))
    }

    static func cardHeight(
        headerHeight: CGFloat?, footerHeight: CGFloat = 0, rowsEmpty: Bool, contentHeight: CGFloat, maxHeight: CGFloat
    ) -> CGFloat {
        let total: CGFloat
        if let headerHeight {
            total =
                rowsEmpty
                ? headerHeight
                : headerHeight + ChromeMetrics.Border.width + contentHeight + Self.inset * 2 + footerHeight
        } else {
            total = contentHeight + Self.inset * 2 + footerHeight
        }
        return min(total, maxHeight)
    }

    static func verticalOrigin(
        anchorRect: NSRect, cardHeight: CGFloat, containerHeight: CGFloat, forceAbove: Bool?
    ) -> (y: CGFloat, above: Bool) {
        let below = anchorRect.minY - cardHeight - Self.gap
        let above = anchorRect.maxY + Self.gap
        let maxY = max(Self.margin, containerHeight - cardHeight - Self.margin)
        let useAbove = forceAbove ?? (below < Self.margin)
        let rawY = useAbove ? above : below
        return (max(Self.margin, min(rawY, maxY)), useAbove)
    }

    func open(rows: [Row]) {
        guard let (window, contentView) = openingContext() else { return }
        present(rowsCard(rows), in: window, on: contentView)
    }

    func open(content: NSView) {
        guard let (window, contentView) = openingContext() else { return }
        present(contentCard(content, in: contentView), in: window, on: contentView)
    }

    // Updates rows in place so a pinned header keeps first responder while filtering.
    func replace(rows: [Row]) {
        guard let card else { return }
        guard let rowsHost else {
            guard let contentView = unmountForReplace() else { return }
            mount(rowsCard(rows), on: contentView)
            return
        }
        let contentHeight = populate(rows, in: rowsHost.stack)
        shownRows = (rows, contentHeight)
        applyRowsVisibility(empty: rows.isEmpty, host: rowsHost)
        rowsHost.scroll.contentView.scroll(to: .zero)
        rowsHost.scroll.reflectScrolledClipView(rowsHost.scroll.contentView)
        card.frame.size = anchoredSize(rows: rows, contentHeight: contentHeight)
        reposition()
    }

    func replace(content: NSView) {
        guard let contentView = unmountForReplace() else { return }
        mount(contentCard(content, in: contentView), on: contentView)
    }

    func reapplyTheme() {
        card?.reapplyTheme()
        rowsHost?.divider?.reapplyTheme()
    }

    private func unmountForReplace() -> NSView? {
        guard let old = card, let contentView = anchor?.window?.contentView else { return nil }
        old.removeFromSuperview()
        rowsHost = nil
        return contentView
    }

    private func rowsCard(_ rows: [Row]) -> PopoverCard {
        let stack = makeRowStack()
        let contentHeight = populate(rows, in: stack)
        let (built, host) = assembleRowsCard(around: stack)
        rowsHost = host
        shownRows = (rows, contentHeight)
        applyRowsVisibility(empty: rows.isEmpty, host: host)
        lockedAbove = chooseLockedSide(rowsEmpty: rows.isEmpty, contentHeight: contentHeight)
        built.frame.size = anchoredSize(rows: rows, contentHeight: contentHeight)
        return built
    }

    private func contentCard(_ content: NSView, in contentView: NSView) -> PopoverCard {
        let (built, trailing) = assembleContentCard(around: content)
        rowsHost = nil
        shownRows = nil
        lockedAbove = nil
        let (size, scrolls) = naturalSize(of: content, in: contentView)
        built.frame.size = size
        if scrolls { trailing.constant -= Self.scrollerGutter }
        return built
    }

    func reveal(_ row: NSView) { scroll?.reveal(row) }

    func close() {
        guard let card else { return }
        self.card = nil
        rowsHost = nil
        shownRows = nil
        lockedAbove = nil
        stopDismissing()
        card.isClosing = true
        Motion.springScaleFade(card, appearing: false, from: trigger(of: card)) { [weak card] in
            card?.removeFromSuperview()
        }
    }

    // Resizes the card in place, keeping its scroll, after the anchor's width changes.
    func refit() {
        guard let card, let shownRows else { return reposition() }
        card.frame.size = anchoredSize(rows: shownRows.rows, contentHeight: shownRows.contentHeight)
        reposition()
    }

    func reposition() {
        guard let card, let anchor, let contentView = anchor.window?.contentView else { return }
        card.layoutSubtreeIfNeeded()
        let size = card.frame.size
        if case .atPointer(let point) = placement {
            card.frame.origin = Self.pointerOrigin(
                point: contentView.convert(point, from: nil), cardSize: size, containerSize: contentView.bounds.size)
            return
        }
        let placementView = boundsView ?? anchor
        let origin = placementView.convert(placementView.bounds, to: contentView)
        let x: CGFloat
        if boundsView != nil, let maxWidth {
            let anchorRect = anchor.convert(anchor.bounds, to: contentView)
            x =
                Self.boundedHorizontal(
                    anchorRect: anchorRect, boundsRect: origin, maxWidth: maxWidth,
                    containerWidth: contentView.bounds.width, inset: boundsInset
                ).x
        } else if case .aboveTrailing(_, let inset) = placement {
            x = Self.trailingOrigin(
                anchorRect: origin, width: size.width, containerWidth: contentView.bounds.width, inset: inset)
        } else {
            x = max(Self.margin, min(origin.minX, contentView.bounds.width - size.width - Self.margin))
        }
        let (y, _) = Self.verticalOrigin(
            anchorRect: origin, cardHeight: size.height, containerHeight: contentView.bounds.height,
            forceAbove: lockedAbove)
        card.frame = NSRect(x: x, y: y, width: size.width, height: size.height)
    }

    private func openingContext() -> (NSWindow, NSView)? {
        guard card == nil, let window = anchor?.window, let contentView = window.contentView else { return nil }
        return (window, contentView)
    }

    private func present(_ built: PopoverCard, in window: NSWindow, on contentView: NSView) {
        mount(built, on: contentView)
        startDismissing(in: window)
        Motion.springScaleFade(built, appearing: true, from: trigger(of: built))
    }

    // The point of the card nearest its anchor or pointer, which it grows out of and closes back into.
    private func trigger(of card: NSView) -> CGPoint? {
        guard let anchor, anchor.window != nil, anchor.window === card.window else { return nil }
        let anchored: NSRect
        if case .atPointer(let point) = placement {
            anchored = NSRect(origin: card.convert(point, from: nil), size: .zero)
        } else {
            anchored = card.convert(anchor.bounds, from: anchor)
        }
        return CGPoint(
            x: min(max(anchored.midX, card.bounds.minX), card.bounds.maxX),
            y: min(max(anchored.midY, card.bounds.minY), card.bounds.maxY))
    }

    private func mount(_ built: PopoverCard, on contentView: NSView) {
        contentView.addSubview(built)
        card = built
        reposition()
    }

    /// Observes resize with `queue: nil`, which runs synchronously; a queue would leave the card stranded for a turn.
    private func startDismissing(in window: NSWindow) {
        let anchorWatch = WindowExitWatch { [weak self] in self?.dismiss() }
        anchor?.addSubview(anchorWatch)
        self.anchorWatch = anchorWatch
        resizeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResizeNotification, object: window, queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.dismiss() }
        }
        dismissObservers = HoverCardView.windowDismissObservers(in: window) { [weak self] in self?.dismiss() }
        let dismissingEvents: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]
        monitor = NSEvent.addLocalMonitorForEvents(matching: dismissingEvents) { [weak self] event in
            let press = Press(event)
            return MainActor.assumeIsolated { self?.swallows(press) ?? false } ? nil : event
        }
    }

    private func stopDismissing() {
        anchorWatch?.onExit = nil
        anchorWatch?.removeFromSuperview()
        anchorWatch = nil
        if let resizeObserver { NotificationCenter.default.removeObserver(resizeObserver) }
        resizeObserver = nil
        for dismissObserver in dismissObservers { NotificationCenter.default.removeObserver(dismissObserver) }
        dismissObservers = []
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    private func dismiss() {
        guard isOpen else { return }
        close()
        onSelfClose?()
    }

    private func swallows(_ press: Press) -> Bool {
        guard let card, let anchor, let window = anchor.window, press.windowNumber == window.windowNumber,
            let contentView = window.contentView
        else { return false }
        if press.isKey {
            guard press.isEscape else { return false }
            if let editor = window.firstResponder as? NSTextView, editor.hasMarkedText() { return false }
            if absorbsEscape?() == true { return true }
            dismiss()
            return true
        }
        if card.frame.contains(contentView.convert(press.location, from: nil)) { return false }
        let hit = contentView.hitTest(contentView.superview?.convert(press.location, from: nil) ?? press.location)
        dismiss()
        return anchorToggles && hit?.isDescendant(of: anchor) == true
    }

    private func anchoredSize(rows: [Row], contentHeight: CGFloat) -> NSSize {
        guard let anchor else { return card?.frame.size ?? .zero }
        let width: CGFloat
        if let boundsView, let maxWidth {
            let boundsWidth =
                anchor.window?.contentView.map { boundsView.convert(boundsView.bounds, to: $0).width }
                ?? boundsView.bounds.width
            width = min(maxWidth, max(0, boundsWidth - boundsInset * 2))
        } else if case .aboveTrailing(let fixed, _) = placement {
            width = fixed
        } else if case .atPointer = placement {
            width = Self.pointerWidth(widestRow: Self.widest(rows))
        } else {
            let floor = max(anchor.bounds.width, Self.minWidth)
            var measured = floor
            if let cap = fitsRowsUpTo {
                measured = min(max(Self.widest(rows) + Self.inset * 2, floor), max(cap, floor))
            }
            width = measured
        }
        let room = roomBesideAnchor()
        let cap = growsToRoom ? room : min(room, Self.maxHeight)
        let height = Self.cardHeight(
            headerHeight: measuredHeaderHeight(), footerHeight: footerHeight, rowsEmpty: rows.isEmpty,
            contentHeight: contentHeight, maxHeight: cap)
        return NSSize(width: width, height: height)
    }

    private static func widest(_ rows: [Row]) -> CGFloat { rows.map(\.view.fittingSize.width).max() ?? 0 }

    private var footerHeight: CGFloat { footerView?.fittingSize.height ?? 0 }

    private func measuredHeaderHeight() -> CGFloat? {
        guard let headerView else { return nil }
        headerView.layoutSubtreeIfNeeded()
        return headerView.fittingSize.height
    }

    // Locks a pinned-header card to one side of its anchor so filtering never moves the input across the header.
    private func chooseLockedSide(rowsEmpty: Bool, contentHeight: CGFloat) -> Bool? {
        if case .aboveTrailing = placement { return true }
        guard let headerHeight = measuredHeaderHeight(), let anchor, let contentView = anchor.window?.contentView else {
            return nil
        }
        let placementView = boundsView ?? anchor
        let origin = placementView.convert(placementView.bounds, to: contentView)
        let below = origin.minY - Self.gap - Self.margin
        let above = contentView.bounds.height - origin.maxY - Self.gap - Self.margin
        let minBelow =
            headerHeight + ChromeMetrics.Border.width + ChromeMetrics.Height.control + Self.inset * 2 + footerHeight
        if below >= minBelow || below >= above { return false }
        let wanted = Self.cardHeight(
            headerHeight: headerHeight, footerHeight: footerHeight, rowsEmpty: rowsEmpty, contentHeight: contentHeight,
            maxHeight: Self.maxHeight)
        return below < wanted && above > below
    }

    // The taller of the spaces below and above the anchor, or the locked side's room for a pinned-header card.
    private func roomBesideAnchor() -> CGFloat {
        guard let anchor, let contentView = anchor.window?.contentView else { return Self.minRoom }
        if case .atPointer = placement { return contentView.bounds.height - Self.margin * 2 }
        let placementView = boundsView ?? anchor
        let origin = placementView.convert(placementView.bounds, to: contentView)
        let below = origin.minY - Self.gap - Self.margin
        let above = contentView.bounds.height - origin.maxY - Self.gap - Self.margin
        if let lockedAbove {
            let side = lockedAbove ? above : below
            return max(side, measuredHeaderHeight() ?? Self.minRoom)
        }
        return max(below, above, Self.minRoom)
    }

    private func naturalSize(of content: NSView, in contentView: NSView) -> (size: NSSize, scrolls: Bool) {
        content.layoutSubtreeIfNeeded()
        let fitting = content.fittingSize
        let natural = NSSize(
            width: fitting.width + Self.inset * 2, height: fitting.height + Self.inset * 2)
        let height = min(natural.height, contentView.bounds.height - Self.margin * 2)
        let scrolls = height < natural.height
        let width = natural.width + (scrolls ? Self.scrollerGutter : 0)
        return (NSSize(width: width, height: height), scrolls)
    }

    private func makeRowStack() -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = Self.rowSpacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }

    // Each row joins the stack before its width constraint, which throws without a common ancestor.
    private func populate(_ rows: [Row], in stack: NSStackView) -> CGFloat {
        for existing in stack.arrangedSubviews { existing.removeFromSuperview() }
        var contentHeight: CGFloat = 0
        for row in rows {
            if contentHeight > 0 { contentHeight += stack.spacing }
            stack.addArrangedSubview(row.view)
            row.view.heightAnchor.constraint(equalToConstant: row.height).isActive = true
            row.view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            contentHeight += row.height
        }
        return contentHeight
    }

    private func applyRowsVisibility(empty: Bool, host: RowsHost) {
        guard let divider = host.divider, let headerOnlyBottom = host.headerOnlyBottom,
            let dividerTop = host.dividerTop, let scrollTop = host.scrollTop
        else { return }
        divider.isHidden = empty
        host.scroll.isHidden = empty
        footerView?.isHidden = empty
        if empty {
            host.scrollBottom.isActive = false
            scrollTop.isActive = false
            dividerTop.isActive = false
            headerOnlyBottom.isActive = true
        } else {
            headerOnlyBottom.isActive = false
            dividerTop.isActive = true
            scrollTop.isActive = true
            host.scrollBottom.isActive = true
        }
    }

    private func assembleRowsCard(around stack: NSStackView) -> (card: PopoverCard, host: RowsHost) {
        let (scroll, doc, _) = makeScroll(around: stack)
        self.scroll = scroll

        let card = PopoverCard()
        CardChrome.apply(to: card, tier: .overlay)
        card.translatesAutoresizingMaskIntoConstraints = true
        card.addSubview(scroll)

        if let footerView {
            footerView.removeFromSuperview()
            footerView.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(footerView)
            NSLayoutConstraint.activate([
                footerView.leadingAnchor.constraint(equalTo: card.leadingAnchor),
                footerView.trailingAnchor.constraint(equalTo: card.trailingAnchor),
                footerView.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            ])
        }
        let scrollBottom = scroll.bottomAnchor.constraint(equalTo: footerView?.topAnchor ?? card.bottomAnchor)
        var constraints: [NSLayoutConstraint] = [
            scroll.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            doc.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            doc.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
        ]

        let host: RowsHost
        if let headerView {
            headerView.removeFromSuperview()
            headerView.translatesAutoresizingMaskIntoConstraints = false
            let divider = Divider()
            card.addSubview(headerView)
            card.addSubview(divider)

            let headerOnlyBottom = headerView.bottomAnchor.constraint(equalTo: card.bottomAnchor)
            let dividerTop = divider.topAnchor.constraint(equalTo: headerView.bottomAnchor)
            let scrollTop = scroll.topAnchor.constraint(equalTo: divider.bottomAnchor)
            constraints += [
                headerView.leadingAnchor.constraint(equalTo: card.leadingAnchor),
                headerView.trailingAnchor.constraint(equalTo: card.trailingAnchor),
                headerView.topAnchor.constraint(equalTo: card.topAnchor),
                divider.leadingAnchor.constraint(equalTo: card.leadingAnchor),
                divider.trailingAnchor.constraint(equalTo: card.trailingAnchor),
                dividerTop,
                scrollTop,
                scrollBottom,
            ]
            host = RowsHost(
                stack: stack, scroll: scroll, divider: divider, headerOnlyBottom: headerOnlyBottom,
                dividerTop: dividerTop, scrollTop: scrollTop, scrollBottom: scrollBottom)
        } else {
            constraints += [scroll.topAnchor.constraint(equalTo: card.topAnchor), scrollBottom]
            host = RowsHost(
                stack: stack, scroll: scroll, divider: nil, headerOnlyBottom: nil,
                dividerTop: nil, scrollTop: nil, scrollBottom: scrollBottom)
        }
        NSLayoutConstraint.activate(constraints)
        return (card, host)
    }

    private func assembleContentCard(around content: NSView) -> (card: PopoverCard, trailing: NSLayoutConstraint) {
        let (scroll, doc, trailing) = makeScroll(around: content)
        self.scroll = scroll

        let card = PopoverCard()
        CardChrome.apply(to: card, tier: .overlay)
        card.translatesAutoresizingMaskIntoConstraints = true
        card.addSubview(scroll)

        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: card.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            doc.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            doc.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
        ])
        return (card, trailing)
    }

    private func makeScroll(around content: NSView) -> (
        scroll: FadingScrollView, doc: FlippedView, trailing: NSLayoutConstraint
    ) {
        content.translatesAutoresizingMaskIntoConstraints = false
        let doc = FlippedView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(content)
        let scroll = FadingScrollView(document: doc)
        let trailing = content.trailingAnchor.constraint(equalTo: doc.trailingAnchor, constant: -Self.inset)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: doc.topAnchor, constant: Self.inset),
            content.leadingAnchor.constraint(equalTo: doc.leadingAnchor, constant: Self.inset),
            trailing,
            content.bottomAnchor.constraint(equalTo: doc.bottomAnchor, constant: -Self.inset),
        ])
        return (scroll, doc, trailing)
    }
}

/// A closing card still fades on screen, and a click landing on it must not choose a row of a list that is gone.
private final class PopoverCard: ShadowCardView, ThemeReapplying {
    var isClosing = false

    func reapplyTheme() { CardChrome.reapplyTheme(to: self, tier: .overlay) }

    override func hitTest(_ point: NSPoint) -> NSView? { isClosing ? nil : super.hitTest(point) }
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
