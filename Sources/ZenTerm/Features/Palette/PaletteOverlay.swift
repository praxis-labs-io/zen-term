import AppKit

protocol PaletteRowView: NSView {
    var isSelected: Bool { get set }
    var onActivate: (() -> Void)? { get set }
}

class SelectableRowView: ListRow, PaletteRowView {
    static let detailMaxWidth: CGFloat = 220

    static let detailMinWidth: CGFloat = 120

    // Below the title's compression resistance, so a long detail gives way to its floor before the title truncates.
    private static let detailYield = NSLayoutConstraint.Priority(NSLayoutConstraint.Priority.defaultLow.rawValue - 1)

    var onActivate: (() -> Void)? {
        get { onChoose }
        set { onChoose = newValue ?? {} }
    }
    var isSelected: Bool {
        get { isHighlighted }
        set { isHighlighted = newValue }
    }

    let detailLabel: NSTextField
    private let detailFloor: NSLayoutConstraint

    var detail: String {
        get { detailLabel.stringValue }
        set {
            detailLabel.stringValue = newValue
            detailLabel.isHidden = newValue.isEmpty
            detailFloor.constant = min(detailLabel.intrinsicContentSize.width, Self.detailMinWidth)
        }
    }

    init(
        _ content: Content, titleAccessory: NSView? = nil,
        accessories: (_ detail: NSTextField) -> [NSView] = { [$0] }
    ) {
        let label = NSTextField(labelWithString: "")
        label.font = ChromeType.font(.caption)
        label.alignment = .right
        label.lineBreakMode = .byTruncatingTail
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(Self.detailYield, for: .horizontal)
        label.isHidden = true
        let floor = label.widthAnchor.constraint(greaterThanOrEqualToConstant: 0)
        floor.priority = .defaultHigh
        NSLayoutConstraint.activate([
            label.widthAnchor.constraint(lessThanOrEqualToConstant: Self.detailMaxWidth), floor,
        ])
        detailLabel = label
        detailFloor = floor
        super.init(content, accessories: accessories(label), titleAccessory: titleAccessory) {}
        applyDetailInk()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func reapplyTheme() {
        super.reapplyTheme()
        applyDetailInk()
    }

    private func applyDetailInk() { detailLabel.textColor = Theme.current.chrome.ink(.muted) }
}

class PaletteOverlay: ModalShell, ModalOverlay {
    #if DEBUG
        private let scopedMotion = Motion.scopedSettings
    #endif

    static let width: CGFloat = ChromeMetrics.Modal.palette
    static let actionsChord = Chord(command: true, key: "k")
    private static let actionsHint = HintFooter.Hint(keys: actionsChord.displayGlyph, label: "Actions")
    private static let searchInset = ChromeMetrics.Spacing.s12
    private static let searchRowHeight = ChromeMetrics.Height.xl
    static let maxListHeight: CGFloat = 320
    private static let emptyListHeight = ChromeMetrics.Height.xl
    static let fullHeight = searchRowHeight + ChromeMetrics.Border.width + maxListHeight + HintFooter.height
    static let actionsPlacement = ListPopover.Placement.aboveTrailing(
        width: ChromeMetrics.ControlWidth.list, inset: ChromeMetrics.Spacing.s8)
    // Below every other vertical constraint in the card, so a short window shrinks the list before anything else.
    private static let listHeightPriority = NSLayoutConstraint.Priority(
        NSLayoutConstraint.Priority.defaultLow.rawValue - 1)

    private let searchGlyph = NSImageView()
    private let searchField = NSTextField()
    private var appliedQuery = ""
    private let searchRow = NSStackView()
    private let searchPlaceholder: String
    private let divider = Divider()
    private let rowsStack = NSStackView()
    private let scrollView: FadingScrollView
    private let emptyLabel: EmptyStateLabel
    private let defaultEmptyText: String
    let footer: HintFooter
    private let actionsMenu = RowMenu()
    private var actionsRow: AnyHashable?
    private var actionsShown: [[String]] = []
    private let listVerticalInset: CGFloat = ChromeMetrics.Spacing.s8
    private var settledListHeight: CGFloat = 0
    private var requestedListHeight = PaletteOverlay.maxListHeight
    private static let slide = "transform.translation.y"
    private lazy var listHeight: NSLayoutConstraint = {
        let height = scrollView.heightAnchor.constraint(equalToConstant: Self.maxListHeight)
        height.priority = Self.listHeightPriority
        return height
    }()
    private struct LaidOutRow {
        let id: AnyHashable?
        let view: PaletteRowView
        let height: NSLayoutConstraint
    }
    private var laidOutRows: [LaidOutRow] = []
    // More than the tallest list shows, so the rows still to come never change what is on screen.
    private static let rowsAtOpen = 16
    private static let rowsPerBatch = 12
    private static let batchInterval: TimeInterval = 1.0 / 60
    private var openingRows: Int?
    private var clock: MainClock = TimerClock()
    private var cancelFillIn: MainClock.Cancel?
    var laidOutIdentities: [AnyHashable?] { laidOutRows.map(\.id) }
    // Shown as an example with no session behind it: the height holds, no scroller or actions show and only Escape cancels.
    let presentsSample: Bool
    private(set) var selected = 0
    // False once an arrow or the pointer moved the selection. A subclass that reselects across a refresh carries it over.
    var selectionIsDefault = true
    private var animatesNextReload = false
    // A detached list has no viewport to scroll into, so its reveal waits for the presented layout.
    private var revealsOnPresent = false
    private lazy var fillSlide = RowFillSlide(host: rowsStack)
    private(set) lazy var transition = PaletteTransition(in: stage)
    private let contents = NSStackView()
    // Clips a switch to the card, whose own layer draws a shadow and cannot.
    private let stage = NSView()
    // Set as the panel takes another's place. Read it through `isStillSwitching`, which ends it with the motion.
    private var isSwitching = false
    var isResizingList: Bool { listHeight.constant != requestedListHeight }

    init(
        placeholder: String, emptyText: String, presentsSample: Bool = false, fillsInOn: MainClock? = nil,
        onDismiss: @escaping () -> Void
    ) {
        self.presentsSample = presentsSample
        self.emptyLabel = EmptyStateLabel(emptyText)
        self.defaultEmptyText = emptyText
        self.searchPlaceholder = placeholder
        self.footer = HintFooter([], inset: Self.searchInset)
        let doc = FlippedView()
        self.scrollView = FadingScrollView(document: doc)
        super.init(width: Self.width, placement: .pinnedTop(fullHeight: Self.fullHeight), onCancel: onDismiss)
        if presentsSample {
            yieldWidthToWindow()
            scrollView.hasVerticalScroller = false
        }

        searchGlyph.image = IconCatalog.image("magnifyingglass", pointSize: ChromeMetrics.Icon.md, weight: .regular)
        searchGlyph.contentTintColor = Theme.current.chrome.ink(.muted)
        searchGlyph.setContentHuggingPriority(.required, for: .horizontal)
        searchField.font = ChromeType.font(.title, weight: .regular)
        applyPlaceholder()
        searchField.isBordered = false
        searchField.makeSingleLine()
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.textColor = Theme.current.chrome.ink(.normal)
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchRow.setViews([searchGlyph, searchField], in: .leading)
        searchRow.orientation = .horizontal
        searchRow.alignment = .centerY
        searchRow.spacing = ChromeMetrics.Spacing.s8
        searchRow.edgeInsets = NSEdgeInsets(top: 0, left: Self.searchInset, bottom: 0, right: Self.searchInset)

        rowsStack.orientation = .vertical
        rowsStack.spacing = 0
        rowsStack.alignment = .leading
        rowsStack.translatesAutoresizingMaskIntoConstraints = false
        doc.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(rowsStack)

        emptyLabel.alignment = .center
        emptyLabel.isHidden = true
        scrollView.contentView.addSubview(emptyLabel)

        let stack = contents
        stack.setViews([searchRow, divider, scrollView, footer], in: .leading)
        stack.orientation = .vertical
        stack.spacing = 0
        stack.alignment = .leading
        stage.wantsLayer = true
        stage.layer?.cornerRadius = ChromeMetrics.Radius.surface
        stage.layer?.masksToBounds = true
        embed(stage)
        stack.translatesAutoresizingMaskIntoConstraints = false
        stage.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: stage.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: stage.trailingAnchor),
            stack.topAnchor.constraint(equalTo: stage.topAnchor),
            stack.bottomAnchor.constraint(equalTo: stage.bottomAnchor),
            searchRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            searchRow.heightAnchor.constraint(equalToConstant: Self.searchRowHeight),
            divider.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scrollView.widthAnchor.constraint(equalTo: stack.widthAnchor),
            footer.widthAnchor.constraint(equalTo: stack.widthAnchor),
            listHeight,

            doc.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            doc.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            doc.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),
            rowsStack.topAnchor.constraint(equalTo: doc.topAnchor, constant: listVerticalInset),
            rowsStack.leadingAnchor.constraint(equalTo: doc.leadingAnchor, constant: ChromeMetrics.Spacing.s8),
            rowsStack.trailingAnchor.constraint(equalTo: doc.trailingAnchor, constant: -ChromeMetrics.Spacing.s8),
            rowsStack.bottomAnchor.constraint(equalTo: doc.bottomAnchor, constant: -listVerticalInset),

            emptyLabel.centerXAnchor.constraint(equalTo: scrollView.contentView.centerXAnchor),
            emptyLabel.leadingAnchor.constraint(
                greaterThanOrEqualTo: scrollView.contentView.leadingAnchor, constant: Self.searchInset),
            emptyLabel.topAnchor.constraint(
                equalTo: scrollView.contentView.topAnchor, constant: ChromeMetrics.Spacing.s20),
        ])

        for name in [NSScrollView.willStartLiveScrollNotification, NSScrollView.didLiveScrollNotification] {
            NotificationCenter.default.addObserver(
                self, selector: #selector(settlePresentation), name: name, object: scrollView)
        }

        if let fillsInOn {
            clock = fillsInOn
            openingRows = Self.rowsAtOpen
        }
        layOutRows()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func focusInitialResponder() {
        if let card = confirm.card { card.focusInitialResponder() } else { focusQuery() }
    }

    func presentConfirm(_ prompt: ConfirmPrompt, onConfirm: @escaping () -> Void) {
        settlePresentation()
        actionsMenu.close()
        confirm.present(
            ConfirmCard(
                prompt, onCancel: { [weak self] in self?.dismissConfirm() },
                onConfirm: { [weak self] in
                    self?.dismissConfirm()
                    onConfirm()
                }))
    }

    func dismissConfirm() {
        confirm.dismiss { [weak self] in self?.focusQuery() }
    }

    // Declared on the class: the protocol extension's default would otherwise answer for a panel that overrides it.
    func handle(_ chord: ReservedChord) -> Bool { false }

    func focusQuery() {
        window?.makeFirstResponder(searchField)
    }

    override func reapplyTheme() {
        super.reapplyTheme()
        let chrome = Theme.current.chrome
        searchGlyph.contentTintColor = chrome.ink(.muted)
        searchField.textColor = chrome.ink(.normal)
        searchField.applyThemedEditor()
        applyPlaceholder()
        emptyLabel.reapplyTheme()
        reapplyKeymap()
    }

    // What the rows read. Any other change leaves the list and its selection alone.
    var readsConfig: ConfigChange { [.keymap, .floats] }

    // Scrolls only as far as the changed rows need, the first one winning, and never in one jump. AppKit clamps a scroll to
    // the list, so rows that a shorter list pulls down ease there; it blanks labels outside the viewport, so the rest scrolls.
    func holdingScroll(_ change: () -> ClosedRange<Int>) {
        settlePresentation()
        stopScroll()
        let clip = scrollView.contentView
        let held = clip.bounds.minY
        let inFlight = rowsStack.layer?.presentation()?.value(forKeyPath: Self.slide) as? CGFloat ?? 0
        let shown = change()
        guard window != nil, let document = scrollView.documentView, let rowsLayer = rowsStack.layer else { return }
        document.layoutSubtreeIfNeeded()
        let frames = [shown.lowerBound, shown.upperBound].map { index in
            let row = laidOutRows[index].view
            return row.convert(row.bounds, to: document).insetBy(dx: 0, dy: -listVerticalInset)
        }
        let end = max(0, document.frame.height - settledListHeight)
        let start = min(held, end)
        let top = min(max(0, min(max(held, frames[1].maxY - settledListHeight), frames[0].minY)), end)
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: start))
        scrollView.reflectScrolledClipView(clip)
        guard top != held else { return }
        PointerRest.restUntilPointerMoves()
        if start != held { Motion.ease(rowsLayer, keyPath: Self.slide, to: CGFloat(0), from: inFlight + start - held) }
        if top != start { scroll(to: top, over: Motion.isReduceMotionEnabled() ? 0 : Motion.fadeDuration) }
    }

    // A sliding row takes clicks where it will land, not where it is drawn.
    func clickRow(_ action: (PaletteOverlay) -> Void) {
        guard rowsStack.layer.map({ Motion.isRunning(on: $0, keyPath: Self.slide) }) != true else { return }
        action(self)
    }

    private func stopScroll() { scroll(to: scrollView.contentView.bounds.minY, over: 0) }

    private func scroll(to top: CGFloat, over duration: CFTimeInterval) {
        let clip = scrollView.contentView
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = Motion.easeOutTiming
            clip.animator().setBoundsOrigin(NSPoint(x: clip.bounds.minX, y: top))
        }
    }

    func reapply(_ change: ConfigChange) {
        if !change.isDisjoint(with: readsConfig) { reapplyKeymap() }
    }

    func reapplyKeymap() {
        settlePresentation()
        actionsMenu.close()
        for laidOutRow in laidOutRows { laidOutRow.view.removeFromSuperview() }
        laidOutRows = []
        applyFilter(query: currentQuery)
        reloadRows()
    }

    /// `placeholderString` draws in `placeholderTextColor`, which follows `effectiveAppearance`, not `Theme.current`.
    private func applyPlaceholder() {
        searchField.placeholderAttributedString = NSAttributedString(
            string: searchPlaceholder,
            attributes: [
                .foregroundColor: Theme.current.chrome.ink(.muted),
                .font: searchField.font ?? ChromeType.font(.title, weight: .regular),
            ]
        )
    }

    func numberOfRows() -> Int { fatalError("subclass must override numberOfRows()") }

    func makeRow(at index: Int) -> PaletteRowView { fatalError("subclass must override makeRow(at:)") }

    // Runs on every reload for each row, reused or new, for what a row shows that its identity does not hold.
    func updateRow(_ row: PaletteRowView, at index: Int) {}

    /// Nil by default: reuse by position would hand one row's baked-in content to a different entry.
    func rowIdentity(at index: Int) -> AnyHashable? { nil }

    func isSelectable(at index: Int) -> Bool { true }

    func emptyText(for query: String) -> String { defaultEmptyText }

    func returnAction(at index: Int) -> String? { nil }

    var offersActions: Bool { false }

    func menuTitle(at index: Int) -> String? { nil }

    func menuGroups(at index: Int) -> [[RowMenu.Item]] { [] }

    var isActionsMenuOpen: Bool { actionsMenu.isOpen }

    func closeActionsMenu() { actionsMenu.close() }

    var ignoresRowPointing: Bool { isActionsMenuOpen }

    func shortcutHints(at index: Int) -> [HintFooter.Hint] { [] }

    // True where the panel takes Tab. Otherwise Tab moves the keyboard, as in any field.
    func toggleFold(at index: Int) -> Bool { false }

    func applyFilter(query: String) { fatalError("subclass must override applyFilter(query:)") }

    func activate(index: Int, modifiers: NSEvent.ModifierFlags) {
        fatalError("subclass must override activate(index:modifiers:)")
    }

    func activateRow(at index: Int) {
        guard isSelectable(at: index) else { return }
        selected = index
        updateHighlight()
        activate(index: index, modifiers: [])
    }

    private func reloadRows(scrolls: Bool = true) {
        cancelFillIn?()
        openingRows = nil
        layOutRows(scrolls: scrolls)
    }

    private func layOutRows(scrolls: Bool = true) {
        keepingGlide { fillSlide.placeInPlace { rebuildRows(scrolls: scrolls) } }
    }

    // Reused rows stay arranged: detaching drops the width constraint but keeps the height one, stacking a duplicate.
    private func rebuildRows(scrolls: Bool) {
        var reusable: [AnyHashable: LaidOutRow] = [:]
        for row in laidOutRows {
            if let id = row.id { reusable[id] = row }
        }

        let count = min(numberOfRows(), openingRows ?? .max)
        var next: [LaidOutRow] = []
        var arrived: [PaletteRowView] = []
        var total: CGFloat = 0
        for index in 0..<count {
            let id = rowIdentity(at: index)
            let reused = id.flatMap { reusable.removeValue(forKey: $0) }
            let row = layOutRow(at: index, id: id, reusing: reused)
            if reused == nil, animatesNextReload { arrived.append(row.view) }
            next.append(row)
            total += row.height.constant
        }

        let kept = Set(next.map { ObjectIdentifier($0.view) })
        for row in laidOutRows where !kept.contains(ObjectIdentifier(row.view)) {
            row.view.removeFromSuperview()
        }
        laidOutRows = next

        emptyLabel.isHidden = count != 0
        if count == 0 { emptyLabel.stringValue = emptyText(for: currentQuery) }
        let fitted = count == 0 ? Self.emptyListHeight : min(total + 2 * listVerticalInset, Self.maxListHeight)
        setListHeight(presentsSample ? Self.maxListHeight : fitted)
        selected = defaultSelectionIndex()
        selectionIsDefault = true
        updateHighlight()
        if scrolls { scrollSelectedToVisible() }
        for row in arrived {
            row.wantsLayer = true
            row.layer?.opacity = 0
            Motion.fade(row, to: 1)
        }
    }

    private func layOutRow(at index: Int, id: AnyHashable?, reusing reused: LaidOutRow?) -> LaidOutRow {
        let row: LaidOutRow
        if let reused {
            reused.height.constant = Self.height(of: reused.view, at: index)
            rowsStack.insertArrangedSubview(reused.view, at: index)
            row = reused
        } else {
            let view = makeRow(at: index)
            rowsStack.insertArrangedSubview(view, at: index)
            (view as? ListRow).map(fillSlide.adopt)
            let heightConstraint = view.heightAnchor.constraint(equalToConstant: Self.height(of: view, at: index))
            NSLayoutConstraint.activate([
                view.widthAnchor.constraint(equalTo: rowsStack.widthAnchor), heightConstraint,
            ])
            row = LaidOutRow(id: id, view: view, height: heightConstraint)
        }
        updateRow(row.view, at: index)
        row.view.onActivate = { [weak self] in self?.clickRow { $0.activateRow(at: index) } }
        (row.view as? ListRow)?.onPointerEnter = { [weak self] in self?.pointRow(at: index) }
        return row
    }

    private func layOutRemainingRows(upTo limit: Int = .max) {
        guard openingRows != nil else { return }
        let end = min(numberOfRows(), limit)
        for index in laidOutRows.count..<max(laidOutRows.count, end) {
            laidOutRows.append(layOutRow(at: index, id: rowIdentity(at: index), reusing: nil))
        }
        if laidOutRows.count >= numberOfRows() { openingRows = nil }
    }

    // Rows added below move the coordinates the highlight glides in, so the first batch waits for the motion to end.
    private func fillInRows(after delay: TimeInterval = Motion.Palette.landed) {
        guard openingRows != nil else { return }
        cancelFillIn = clock.schedule(after: delay) { [weak self] in
            guard let self, superview != nil else { return }
            layOutRemainingRows(upTo: laidOutRows.count + Self.rowsPerBatch)
            fillInRows(after: Self.batchInterval)
        }
    }

    private static func height(of row: PaletteRowView, at index: Int) -> CGFloat {
        guard row is PaletteSectionHeader else { return ChromeMetrics.Height.lg }
        return PaletteSectionHeader.height + (index == 0 ? 0 : PaletteSectionHeader.sectionGap)
    }

    private func setListHeight(_ height: CGFloat) {
        resizeList(
            from: listHeight.constant, to: height, animated: animatesNextReload || isStillSwitching(),
            over: Motion.fadeDuration, timing: Motion.easeOutTiming)
    }

    // A short window gives the list less than it asks for, so the height it will have is laid out before it is animated to.
    private func resizeList(
        from shown: CGFloat, to height: CGFloat, animated: Bool, over duration: CFTimeInterval,
        timing: CAMediaTimingFunction
    ) {
        requestedListHeight = height
        listHeight.constant = height
        guard superview != nil || animated else { return }
        layoutSubtreeIfNeeded()
        settledListHeight = scrollView.contentView.bounds.height
        guard animated, !Motion.isReduceMotionEnabled() else { return }
        listHeight.constant = shown
        layoutSubtreeIfNeeded()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = timing
            listHeight.animator().constant = height
        }
    }

    var rowViews: [PaletteRowView] { laidOutRows.map(\.view) }

    var queryField: NSTextField { searchField }

    func resetQuery() {
        searchField.stringValue = ""
        queryDidChange()
        refreshRows()
        stopScroll()
        scrollView.contentView.scroll(to: .zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    private func queryDidChange() {
        guard currentQuery != appliedQuery else { return }
        appliedQuery = currentQuery
        actionsMenu.close()
        for row in rowViews { Motion.Pickers.settle(row) }
        applyFilter(query: appliedQuery)
        reloadRows()
    }

    var currentQuery: String { String(searchField.stringValue.drop(while: \.isWhitespace)) }

    func refreshRows(animated: Bool = false, scrolls: Bool = true) {
        let reload = {
            self.animatesNextReload = animated
            self.reloadRows(scrolls: scrolls)
            self.animatesNextReload = false
        }
        #if DEBUG
            if let scopedMotion {
                Motion.$scopedSettings.withValue(scopedMotion, operation: reload)
                return
            }
        #endif
        reload()
    }

    func reselect(byIdentity identity: AnyHashable?, near heldIndex: Int, scrolls: Bool = true) {
        defer { syncActionsMenu() }
        guard let identity else { return }
        let holds = laidOutRows.indices.contains(heldIndex) && laidOutRows[heldIndex].id == identity
        let anchor = holds ? heldIndex : laidOutRows.firstIndex { $0.id == identity } ?? heldIndex
        guard let index = nearestSelectableIndex(to: anchor) else { return }
        selected = index
        keepingGlide { fillSlide.placeInPlace(updateHighlight) }
        if scrolls { scrollSelectedToVisible() }
    }

    private func nearestSelectableIndex(to anchor: Int) -> Int? {
        let start = min(max(anchor, 0), laidOutRows.count)
        return (start..<laidOutRows.count).first { isSelectable(at: $0) }
            ?? (0..<start).reversed().first { isSelectable(at: $0) }
    }

    func defaultSelectionIndex() -> Int { firstSelectableIndex() }

    private func move(_ delta: Int) {
        if actionsMenu.isOpen { actionsMenu.moveHighlight(delta) } else { moveSelection(delta) }
    }

    private func moveSelection(_ delta: Int) {
        layOutRemainingRows()
        let selectable = laidOutRows.indices.filter { isSelectable(at: $0) }
        guard
            let next = KeyboardFocus.step(
                from: selectable.firstIndex(of: selected), delta: delta, count: selectable.count)
        else { return }
        selected = selectable[next]
        selectionIsDefault = false
        moveHighlight()
        fillSlide.holdInViewport { scrollSelectedToVisible(travelling: delta < 0 ? .up : .down) }
    }

    private func pointRow(at index: Int) {
        guard !ignoresRowPointing else { return }
        guard index != selected, laidOutRows.indices.contains(index), isSelectable(at: index) else { return }
        selected = index
        selectionIsDefault = false
        moveHighlight()
    }

    private func firstSelectableIndex() -> Int {
        (0..<laidOutRows.count).first { isSelectable(at: $0) } ?? 0
    }

    private func moveHighlight() {
        guard Motion.style == .optimized else { return updateHighlight() }
        fillSlide.placeInPlace(updateHighlight)
        for case let row as ListRow in rowViews { row.snapRestingFill() }
    }

    private func updateHighlight() {
        for (i, row) in laidOutRows.enumerated() { row.view.isSelected = (i == selected) }
        refreshBar()
    }

    private func refreshBar() {
        guard laidOutRows.indices.contains(selected), isSelectable(at: selected) else { return footer.setHints([]) }
        let action = returnAction(at: selected).map { HintFooter.Hint(keys: RowMenu.returnKey, label: $0) }
        var hints = [action].compactMap { $0 } + shortcutHints(at: selected)
        if hasActions(at: selected) { hints.append(Self.actionsHint) }
        footer.setHints(hints)
    }

    private func hasActions(at index: Int) -> Bool {
        !presentsSample && offersActions && menuGroups(at: index).joined().contains { $0.shortcut != .returnKey }
    }

    func owns(_ chord: Chord) -> Bool { !presentsSample && offersActions && chord == Self.actionsChord }

    // The backdrop's click. A sample has nowhere to close to.
    override func dismiss() {
        if !presentsSample { super.dismiss() }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard !isDismissing, let chord = Chord(event: event), owns(chord) else {
            return super.performKeyEquivalent(with: event)
        }
        if !event.isARepeat, !isShowingOverlaidCard { toggleActionsMenu() }
        return true
    }

    private func toggleActionsMenu() {
        settlePresentation()
        guard !actionsMenu.isOpen else { return actionsMenu.close() }
        guard laidOutRows.indices.contains(selected), isSelectable(at: selected), hasActions(at: selected)
        else { return }
        openActionsMenu()
    }

    private func openActionsMenu() {
        let groups = menuGroups(at: selected)
        actionsRow = laidOutRows[selected].id
        actionsShown = groups.map { $0.map(\.title) }
        actionsMenu.open(
            groups, titled: menuTitle(at: selected), from: footer,
            placement: Self.actionsPlacement, highlightingFirst: true)
    }

    // A reload can keep the row and still change what it can do.
    private func syncActionsMenu() {
        guard actionsMenu.isOpen else { return }
        let row = laidOutRows.indices.contains(selected) ? laidOutRows[selected].id : nil
        guard row != nil, row == actionsRow, hasActions(at: selected) else { return actionsMenu.close() }
        guard menuGroups(at: selected).map({ $0.map(\.title) }) != actionsShown else { return }
        let highlighted = actionsMenu.highlightedTitle
        openActionsMenu()
        highlighted.map(actionsMenu.highlight(titled:))
    }

    // The footer moves with the list's height, and its own layout runs after this view's.
    override func layout() {
        super.layout()
        guard actionsMenu.isOpen else { return }
        card.layoutSubtreeIfNeeded()
        actionsMenu.reposition()
    }

    override func animateOut(completion: @escaping () -> Void) {
        actionsMenu.close()
        super.animateOut(completion: completion)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { actionsMenu.close() }
    }

    var barHintsForTesting: [HintFooter.Hint] { footer.hints }

    override func animateIn() {
        super.animateIn()
        revealSelectionOnPresent()
        if !presentsSample { transition.open(shownRows()) }
        fillInRows()
    }

    func takePlace(of previous: PaletteOverlay, forward: Bool = true) {
        superview?.layoutSubtreeIfNeeded()
        guard !Motion.isReduceMotionEnabled() else {
            previous.removeFromSuperview()
            revealSelectionOnPresent()
            fillInRows()
            return
        }
        let height = previous.scrollView.frame.height
        let slides = Motion.style == .optimized
        let highlight = slides || selectedRow == nil ? nil : previous.releaseSelection()
        Motion.Palette.continueEntrance(of: previous.card, on: card)
        previous.releaseContents()
        if slides {
            transition.slide(contents, replacing: previous.contents, after: previous.transition, forward: forward)
        } else {
            previous.hideSharedParts()
            transition.dissolveOut(previous.contents, after: previous.transition)
        }
        previous.removeFromSuperview()
        revealSelectionOnPresent()
        if !slides { transition.dissolveIn(shownRows() + [searchField, footer.pairs]) }
        resizeList(
            from: height, to: requestedListHeight, animated: true,
            over: Motion.pageSlideDuration, timing: Motion.landingTiming)
        isSwitching = true
        if let highlight { glideSelection(fromWindow: highlight) }
        fillInRows()
    }

    private func releaseContents() {
        actionsMenu.close()
        listHeight.isActive = false
        scrollView.hasVerticalScroller = false
        searchField.refusesFirstResponder = true
    }

    // Leaves only what differs between two panels, so the parts they share hold still under the dissolve.
    private func hideSharedParts() {
        for shared in [searchGlyph, divider, footer.hairline] { shared.alphaValue = 0 }
    }

    // Ends the motion where it was headed, as the person types, moves or scrolls. A list resizing for any other reason
    // keeps its own pace.
    @objc func settlePresentation() {
        let endsResize = isStillSwitching()
        isSwitching = false
        transition.settle()
        guard endsResize, isResizingList else { return }
        listHeight.constant = requestedListHeight
        layoutSubtreeIfNeeded()
    }

    private func isStillSwitching() -> Bool {
        isSwitching =
            isSwitching
            && (isResizingList || !transition.remnants.isEmpty || fillSlide.slidingFrame(of: .highlight) != nil)
        return isSwitching
    }

    private func shownRows() -> [NSView] {
        let clip = scrollView.contentView
        let shown = clip.convert(clip.bounds, to: rowsStack)
        let rows: [NSView] = laidOutRows.map(\.view).filter { $0.frame.intersects(shown) }
        return emptyLabel.isHidden ? rows : [emptyLabel]
    }

    private var selectedRow: PaletteRowView? {
        guard laidOutRows.indices.contains(selected), isSelectable(at: selected) else { return nil }
        return laidOutRows[selected].view
    }

    // Nil while the selection is scrolled out of sight.
    var selectionFrameInWindow: NSRect? {
        guard selectedRow != nil, let frame = fillSlide.shownFrame(of: .highlight) else { return nil }
        let clip = scrollView.contentView
        guard clip.convert(frame, from: rowsStack).intersects(clip.bounds) else { return nil }
        return rowsStack.convert(frame, to: nil)
    }

    private func releaseSelection() -> NSRect? {
        guard let row = selectedRow, let frame = selectionFrameInWindow else { return nil }
        fillSlide.placeInPlace { row.isSelected = false }
        (row as? ListRow)?.passFillToSlide(.clear)
        return frame
    }

    // Slides the highlight to the selected row from where another panel drew its own.
    func glideSelection(fromWindow frame: NSRect) {
        glideSelection(from: rowsStack.convert(frame, from: nil))
    }

    private func glideSelection(from frame: NSRect) {
        guard let row = selectedRow else { return }
        fillSlide.placeInPlace { row.isSelected = false }
        fillSlide.seedDeparture(.highlight, from: frame)
        row.isSelected = true
    }

    // A list that reloads as it takes another panel's place restarts the glide from where it had got to, held from the
    // top of the list, because the rows' own coordinates start at the bottom and move with their number.
    private func keepingGlide(_ reload: () -> Void) {
        let gliding = isStillSwitching() ? fillSlide.slidingFrame(of: .highlight) : nil
        let held = gliding.flatMap { frame in rowsStack.superview?.convert(frame, from: rowsStack) }
        reload()
        if let held { glideSelection(from: rowsStack.convert(held, from: rowsStack.superview)) }
    }

    private func revealSelectionOnPresent() {
        guard revealsOnPresent else { return }
        revealsOnPresent = false
        scrollSelectedToVisible()
    }

    private func scrollSelectedToVisible(travelling: KeyboardFocus.Travel = .unknown) {
        guard window != nil else {
            revealsOnPresent = true
            return
        }
        guard laidOutRows.indices.contains(selected) else { return }
        stopScroll()
        let stops = laidOutRows.indices.filter { isSelectable(at: $0) }.map { laidOutRows[$0].view }
        KeyboardFocus.reveal(
            laidOutRows[selected].view, among: stops, travelling: travelling,
            in: isResizingList ? settledListHeight : nil)
    }
}

extension PaletteOverlay: NSTextFieldDelegate {
    func controlTextDidChange(_ obj: Notification) {
        settlePresentation()
        queryDidChange()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        settlePresentation()
        switch sel {
        case #selector(NSResponder.moveUp(_:)):
            move(-1)
            return true
        case #selector(NSResponder.moveDown(_:)):
            move(1)
            return true
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertLineBreak(_:)):
            if KeyboardFocus.isKeyRepeating || actionsMenu.chooseHighlighted() { return true }
            guard laidOutRows.indices.contains(selected), isSelectable(at: selected) else { return true }
            activate(index: selected, modifiers: NSApp.currentEvent?.modifierFlags ?? [])
            return true
        case #selector(NSResponder.insertTab(_:)):
            return toggleFold(at: selected)
        default:
            return false
        }
    }
}
