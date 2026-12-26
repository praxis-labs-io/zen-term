import AppKit

final class SettingsOverlay: ModalShell, ModalOverlay {
    private let sections: [SettingsSection]
    private let capturer: KeybindCapturing?

    private static let cardSize = NSSize(width: ChromeMetrics.Modal.wide, height: ChromeMetrics.Modal.settingsHeight)

    private let navIntent = SettingsNavIntent()
    private let navBackground = NSView()
    private let navStack = NSStackView()
    private let navScroll = FadingScrollView()
    private var navRows: [NavRow] = []
    private var searchResultRows: [NavRow] = []
    private var isShowingSearchResults = false
    private lazy var navFillSlide = RowFillSlide(host: navStack)
    private let detailContainer = NSView()
    private var selectedIndex = 0
    private var mountedIndex: Int?
    private weak var detailHeader: NSView?
    private weak var detailStack: NSStackView?
    private var detailFooterViews: [NSView] = []
    private var question: SettingsQuestion?
    private var isMarking = false
    private var isTornDown = false
    private var resignKeyObserver: NSObjectProtocol?
    private let searchField = FieldBox(
        placeholder: "Search Settings",
        suffix: NSTextField(labelWithString: CommandCatalog.spec(for: .toggleSearch).shortcut))
    private var searchQuery = ""
    private let divider = Divider(.vertical)
    private let brandMark = NSImageView()
    private let versionLabel = NSTextField(labelWithString: "")

    init(
        sections: [SettingsSection], capturer: KeybindCapturing?, initialSection: Int = 0,
        onClose: @escaping () -> Void
    ) {
        self.sections = sections
        self.capturer = capturer
        self.selectedIndex = sections.indices.contains(initialSection) ? initialSection : 0
        super.init(width: Self.cardSize.width, onCancel: onClose)
        let cardHeight = card.heightAnchor.constraint(equalToConstant: Self.cardSize.height)
        cardHeight.priority = .defaultHigh
        cardHeight.isActive = true
        embed(buildContent())
        configureResetHandlers()
        selectSection(selectedIndex)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func focusInitialResponder() {
        guard navRows.indices.contains(selectedIndex) else { return }
        if sections[selectedIndex].landing == .support, let first = sections[selectedIndex].detailStops().first {
            window?.makeFirstResponder(first)
        } else {
            window?.makeFirstResponder(navRows[selectedIndex])
        }
    }

    func show(landing: SettingsLanding) {
        guard let index = sections.firstIndex(where: { $0.landing == landing }) else { return }
        requestSection(index)
    }

    override var hasUnsavedChanges: Bool { sections.contains { $0.hasUnsavedChanges } }
    override var isBusy: Bool { sections.contains { $0.isBusy } }
    override var isShowingOverlaidCard: Bool {
        question != nil || super.isShowingOverlaidCard || sections.contains { $0.isShowingOverlaidCard }
    }

    func owns(_ chord: Chord) -> Bool {
        let section = sections[selectedIndex]
        return (section as? EditingSettingsSection)?.owns(chord) == true
            || chord == ModalShell.submitChord && (section.landing == .support || section.protectsDraftOnNavigation)
    }

    func handle(_ chord: ReservedChord) -> Bool {
        if chord == .openSettings {
            cancel()
            return true
        }
        if SettingsSearch.handles(chord) {
            focusSearch()
            return true
        }
        if chord == .reportIssue, !isShowingOverlaidCard {
            show(landing: .support)
            return true
        }
        if !isShowingOverlaidCard, (sections[selectedIndex] as? EditingSettingsSection)?.handle(chord) == true {
            return true
        }
        return false
    }

    override func animateOut(completion: @escaping () -> Void) {
        guard !isDismissing else { return }
        capturer?.endCapture()
        for section in sections { section.sectionWillDismiss() }
        hideSelectedSection()
        super.animateOut(completion: completion)
    }

    override func windowWillTearDown() {
        hideSelectedSection()
        isTornDown = true
    }

    private func hideSelectedSection() {
        navIntent.moved()
        if let mountedIndex, sections.indices.contains(mountedIndex) { sections[mountedIndex].sectionWillHide() }
    }

    private func configureResetHandlers() {
        for section in sections {
            guard let section = section as? ResettableSettingsSection else { continue }
            section.onReset = { [weak self] prompt, decision, resetButton in
                guard let self else { return }
                self.confirm.present(
                    ConfirmCard(
                        prompt,
                        onCancel: { [weak self, weak resetButton] in
                            self?.confirm.dismiss {
                                decision(false)
                                self?.focus(resetButton)
                            }
                        },
                        onConfirm: { [weak self, weak resetButton] in
                            self?.confirm.dismiss {
                                decision(true)
                                self?.focus(resetButton)
                            }
                        }))
            }
        }
    }

    // In place, not via `selectSection`, which would cancel another window's armed keybind capture.
    override func reapplyTheme() {
        super.reapplyTheme()
        navBackground.layer?.backgroundColor = Theme.current.chrome.background.nsColor.cgColor
        searchField.reapplyTheme()
        for row in searchResultRows { row.reapplyTheme() }
        brandMark.contentTintColor = Theme.current.chrome.ink(.muted)
        versionLabel.textColor = Theme.current.chrome.ink(.muted)
        for section in sections { section.reapplyTheme() }
    }

    // The clip view goes in before `drawsBackground = false`, which only applies to the current clip view.
    private func buildContent() -> NSView {
        navStack.orientation = .vertical
        navStack.alignment = .leading
        navStack.spacing = 0
        navStack.edgeInsets = NSEdgeInsets(
            top: Self.navPadding, left: Self.navPadding, bottom: Self.navPadding, right: Self.navPadding)

        let headingRow = NSView()
        headingRow.translatesAutoresizingMaskIntoConstraints = false
        searchField.onChange = { [weak self] in self?.updateSearch() }
        searchField.onArrowDown = { [weak self] in self?.focusFirstSearchResult() }
        searchField.onEnter = { [weak self] in self?.focusFirstSearchResult() }
        searchField.onTab = { [weak self] in self?.focusSearchTabForward() }
        searchField.onBacktab = { [weak self] in self?.focusNavTail() }
        searchField.onEscape = { [weak self] in self?.escapeSearch() }
        headingRow.addSubview(searchField)
        NSLayoutConstraint.activate([
            searchField.leadingAnchor.constraint(equalTo: headingRow.leadingAnchor),
            searchField.trailingAnchor.constraint(equalTo: headingRow.trailingAnchor),
            searchField.centerYAnchor.constraint(equalTo: headingRow.centerYAnchor),
            headingRow.heightAnchor.constraint(equalToConstant: ChromeMetrics.Height.control),
        ])
        navStack.addArrangedSubview(headingRow)
        headingRow.widthAnchor.constraint(
            equalTo: navStack.widthAnchor,
            constant: -(navStack.edgeInsets.left + navStack.edgeInsets.right)
        ).isActive = true

        for (index, section) in sections.enumerated() {
            section.onExitToNav = { [weak self] in self?.focusNav() }
            (section as? EditingSettingsSection)?.owner = self
            section.onDetailChromeChange = { [weak self, weak section] in
                guard let self, let section else { return }
                self.updateDetailChrome(for: section)
            }
            if section.landing == .machines || section.landing == .support, let last = navRows.last {
                navStack.setCustomSpacing(ChromeMetrics.Spacing.settingsNavSectionGap, after: last)
            }
            let row = NavRow(title: section.navTitle, variant: .symbol(section.landing.navSymbol)) { [weak self] in
                self?.requestSection(index, entersDetail: false)
            }

            row.onArrowUp = { [weak self] in self?.moveNav(-1) }
            row.onArrowDown = { [weak self] in self?.moveNav(1) }
            row.onBacktab = { [weak self] in
                guard let self else { return }
                if self.navRows.firstIndex(where: { KeyboardFocus.isFocused($0, in: self.window) }) == 0 {
                    self.focusSearch()
                } else {
                    self.moveNav(-1, wrap: true)
                }
            }
            row.onEnterDetail = { [weak self] in self?.enterDetail() }
            row.onArrowRepeat = { [weak self] delta in self?.repeatNav(delta) }
            row.onArrowRelease = { [weak self] in self?.releaseNav() }
            row.onFocusChanged = { [weak self] in self?.navFocusChanged() }
            row.focusStrengthensCurrent = true
            navRows.append(row)
            navStack.addArrangedSubview(row)
            navFillSlide.adopt(row)
            row.widthAnchor.constraint(
                equalTo: navStack.widthAnchor, constant: -(navStack.edgeInsets.left + navStack.edgeInsets.right)
            ).isActive = true
        }

        detailContainer.translatesAutoresizingMaskIntoConstraints = false

        let footer = makeNavFooter()

        navScroll.translatesAutoresizingMaskIntoConstraints = false
        navScroll.contentView = FlippedClipView()
        navScroll.drawsBackground = false
        navScroll.borderType = .noBorder
        navScroll.documentView = navStack
        navStack.translatesAutoresizingMaskIntoConstraints = false

        let root = NSView()
        root.translatesAutoresizingMaskIntoConstraints = false
        let navWidth = navScroll.widthAnchor.constraint(
            equalTo: root.widthAnchor, multiplier: Self.navWidthRange.upperBound / Self.cardSize.width)
        navWidth.priority = .defaultHigh
        navBackground.translatesAutoresizingMaskIntoConstraints = false
        navBackground.wantsLayer = true
        navBackground.layer?.cornerRadius = ChromeMetrics.Radius.surface
        navBackground.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMinXMaxYCorner]
        navBackground.layer?.backgroundColor = Theme.current.chrome.background.nsColor.cgColor
        root.addSubview(navBackground)
        root.addSubview(navScroll)
        root.addSubview(footer)
        root.addSubview(divider)
        root.addSubview(detailContainer)
        NSLayoutConstraint.activate([
            navBackground.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            navBackground.trailingAnchor.constraint(equalTo: navScroll.trailingAnchor),
            navBackground.topAnchor.constraint(equalTo: root.topAnchor),
            navBackground.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            navScroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            navScroll.topAnchor.constraint(equalTo: root.topAnchor),
            navScroll.widthAnchor.constraint(greaterThanOrEqualToConstant: Self.navWidthRange.lowerBound),
            navScroll.widthAnchor.constraint(lessThanOrEqualToConstant: Self.navWidthRange.upperBound),
            navWidth,
            navScroll.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -ChromeMetrics.Spacing.s8),

            navStack.topAnchor.constraint(equalTo: navScroll.contentView.topAnchor),
            navStack.leadingAnchor.constraint(equalTo: navScroll.contentView.leadingAnchor),
            navStack.widthAnchor.constraint(equalTo: navScroll.contentView.widthAnchor),

            footer.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: Self.navTextInset),
            footer.trailingAnchor.constraint(
                lessThanOrEqualTo: navScroll.trailingAnchor, constant: -Self.footerTrailingInset),
            footer.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -ChromeMetrics.Spacing.s12),

            divider.leadingAnchor.constraint(equalTo: navScroll.trailingAnchor),
            divider.topAnchor.constraint(equalTo: root.topAnchor),
            divider.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            detailContainer.leadingAnchor.constraint(equalTo: divider.trailingAnchor),
            detailContainer.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            detailContainer.topAnchor.constraint(equalTo: root.topAnchor),
            detailContainer.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        return root
    }

    private func makeNavFooter() -> NSView {
        brandMark.image = BrandMark.image("origami")
        brandMark.contentTintColor = Theme.current.chrome.ink(.muted)
        brandMark.imageScaling = .scaleProportionallyUpOrDown
        brandMark.translatesAutoresizingMaskIntoConstraints = false

        versionLabel.stringValue = Self.versionText
        versionLabel.font = Self.versionFont
        versionLabel.textColor = Theme.current.chrome.ink(.muted)
        versionLabel.lineBreakMode = .byTruncatingTail

        let stack = NSStackView(views: [brandMark, versionLabel])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = Self.footerSpacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            brandMark.widthAnchor.constraint(equalToConstant: Self.brandMarkSize),
            brandMark.heightAnchor.constraint(equalToConstant: Self.brandMarkSize),
            versionLabel.widthAnchor.constraint(lessThanOrEqualToConstant: Self.versionMaxWidth),
        ])
        return stack
    }

    static var versionText: String { "v\(AppVersion.current)" }
    static let versionFont: NSFont = ChromeType.font(.body, weight: .medium)
    private static let brandMarkSize: CGFloat = 16
    private static let footerSpacing: CGFloat = ChromeMetrics.Spacing.s6
    // The nav narrows with the card on a small window, down to the width the footer is measured against.
    private static let navWidthRange: ClosedRange<CGFloat> = 168...188
    private static let navPadding = ChromeMetrics.Spacing.s8
    private static let footerTrailingInset = navPadding
    private static let navTextInset = navPadding + ChromeMetrics.Spacing.controlInset
    static var versionMaxWidth: CGFloat {
        navWidthRange.lowerBound - navTextInset - footerTrailingInset - brandMarkSize - footerSpacing
    }

    private func navigation(passingShortcuts: Bool) -> SettingsNavigation {
        let mounted = mountedIndex.map { sections[$0] }
        return SettingsNavigation.resolve(
            busy: isBusy, covered: isShowingOverlaidCard,
            protectsDraft: mounted?.protectsDraftOnNavigation == true,
            dirty: mounted?.hasUnsavedChanges == true, passingShortcuts: passingShortcuts)
    }

    private func requestSection(_ index: Int, entersDetail: Bool = true, arrow: Bool = false) {
        guard sections.indices.contains(index) else { return }
        let hasSearchQuery = !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let exitedSearch = hasSearchQuery && (isShowingSearchResults || mountedIndex == nil)
        if hasSearchQuery {
            searchQuery = ""
            searchField.setText("")
            if exitedSearch {
                isShowingSearchResults = false
                searchResultRows = []
            }
        }
        let decision = navigation(passingShortcuts: arrow && sections[index].landing == .shortcuts)
        guard decision != .blocked else { return }
        if index == selectedIndex {
            if case .confirm = decision {
                leave { [weak self] in
                    self?.mountDetail(index)
                    if entersDetail { self?.enterDetail() }
                }
            } else {
                if exitedSearch { mountDetail(index) } else if !arrow { mountPendingDetail() }
                if entersDetail { enterDetail() }
            }
            return
        }
        let change = { [weak self] in
            self?.selectSection(index)
            if entersDetail { self?.enterDetail() }
        }
        switch decision {
        case .blocked: return
        case .confirm: leave(through: change)
        case .deferShortcuts: markSection(index)
        case .select: change()
        }
    }

    private func selectSection(_ index: Int) {
        guard sections.indices.contains(index) else { return }
        markSection(index)
        window?.displayIfNeeded()
        CATransaction.flush()
        mountDetail(index)
    }

    private func markSection(_ index: Int) {
        navIntent.moved()
        selectedIndex = index
        for (rowIndex, row) in navRows.enumerated() {
            row.isCurrent = rowIndex == index
        }
        isMarking = true
        window?.makeFirstResponder(navRows[index])
        isMarking = false
        navScroll.reveal(navRows[index])
    }

    private func mountDetail(_ index: Int) {
        isShowingSearchResults = false
        searchResultRows = []
        guard searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            mountSearchResults()
            return
        }
        hideSelectedSection()
        mountedIndex = index
        for subview in detailContainer.subviews { subview.removeFromSuperview() }
        let section = sections[index]
        detailStack = nil
        detailFooterViews.removeAll()
        let detailView = section.makeDetailView()
        let detail = FormCard.verticalStack([detailView], spacing: 0)
        installChrome(for: section, in: detail)
        detailStack = detail
        detail.translatesAutoresizingMaskIntoConstraints = false
        detailContainer.addSubview(detail)
        NSLayoutConstraint.activate([
            detail.leadingAnchor.constraint(equalTo: detailContainer.leadingAnchor),
            detail.trailingAnchor.constraint(equalTo: detailContainer.trailingAnchor),
            detail.topAnchor.constraint(equalTo: detailContainer.topAnchor),
            detail.bottomAnchor.constraint(equalTo: detailContainer.bottomAnchor),
        ])
    }

    private func mountSearchResults() {
        hideSelectedSection()
        isShowingSearchResults = true
        mountedIndex = nil
        searchResultRows = []
        for subview in detailContainer.subviews { subview.removeFromSuperview() }
        let results = SettingsSearch.results(for: searchQuery)
        let rowsStack = NSStackView()
        rowsStack.orientation = .vertical
        rowsStack.alignment = .leading
        rowsStack.spacing = SettingsDetail.rowGap
        rowsStack.translatesAutoresizingMaskIntoConstraints = false
        let title = results.count == 1 ? "1 Result" : "\(results.count) Results"
        var lastPage: SettingsLanding?
        for result in results {
            if result.page != lastPage {
                let caption = SectionCaption(result.pageTitle)
                rowsStack.addArrangedSubview(caption)
                lastPage = result.page
            }
            let row = NavRow(
                title: result.row.name,
                onActivate: { [weak self] in self?.openSearchResult(result) })
            row.setDetail("\(result.pageTitle) · \(result.row.group)")
            row.highlightTitle(searchQuery)
            row.onArrowUp = { [weak self] in self?.moveSearchResult(-1) }
            row.onArrowDown = { [weak self] in self?.moveSearchResult(1) }
            row.onTab = { [weak self] in self?.moveSearchTab(1) }
            row.onBacktab = { [weak self] in self?.moveSearchTab(-1) }
            row.onReturn = { [weak self] in self?.openSearchResult(result) }
            row.onEnterDetail = { [weak self] in self?.openSearchResult(result) }
            searchResultRows.append(row)
            rowsStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: rowsStack.widthAnchor).isActive = true
        }
        if results.isEmpty {
            let empty = NSView()
            let message = SettingsDetail.emptyHint("No settings match \u{201c}\(searchQuery)\u{201d}.")
            empty.addSubview(message)
            NSLayoutConstraint.activate([
                empty.heightAnchor.constraint(greaterThanOrEqualToConstant: ChromeMetrics.Modal.settingsHeight / 2),
                empty.widthAnchor.constraint(equalTo: rowsStack.widthAnchor),
                message.centerXAnchor.constraint(equalTo: empty.centerXAnchor),
                message.centerYAnchor.constraint(equalTo: empty.centerYAnchor),
            ])
            rowsStack.addArrangedSubview(empty)
        }
        let scroll = SettingsDetail.scroll(for: rowsStack)
        let clearHint = NSStackView(views: [KeycapView(shortcut: "esc"), SettingsDetail.emptyHint("Clear Search")])
        clearHint.orientation = .horizontal
        clearHint.alignment = .centerY
        clearHint.spacing = ChromeMetrics.Spacing.s4
        let footer = ModalActionBar(leading: [SettingsDetail.openHint()], trailing: [clearHint])
        let detail = FormCard.verticalStack(
            [FormCard.insetRow(ModalHeader(title: title)), scroll, Divider(), FormCard.insetRow(footer)], spacing: 0)
        detail.translatesAutoresizingMaskIntoConstraints = false
        detailContainer.addSubview(detail)
        NSLayoutConstraint.activate([
            detail.leadingAnchor.constraint(equalTo: detailContainer.leadingAnchor),
            detail.trailingAnchor.constraint(equalTo: detailContainer.trailingAnchor),
            detail.topAnchor.constraint(equalTo: detailContainer.topAnchor),
            detail.bottomAnchor.constraint(equalTo: detailContainer.bottomAnchor),
        ])
    }

    private func openSearchResult(_ result: SettingsSearchResult) {
        let destination = SettingsSearch.destination(for: result)
        guard let index = sections.firstIndex(where: { $0.landing == destination.page }) else { return }
        searchField.field.resignFirstResponder()
        searchQuery = ""
        searchField.setText("")
        selectSection(index)
        sections[index].focusRow(result.row)
    }

    private func moveSearchResult(_ delta: Int) {
        guard !searchResultRows.isEmpty else { return }
        let current = searchResultRows.firstIndex { KeyboardFocus.isFocused($0, in: window) }
        guard let next = KeyboardFocus.step(from: current, delta: delta, count: searchResultRows.count) else { return }
        window?.makeFirstResponder(searchResultRows[next])
        KeyboardFocus.reveal(searchResultRows[next], among: searchResultRows)
    }

    private func moveSearchTab(_ delta: Int) {
        guard !searchResultRows.isEmpty else { return }
        let current = searchResultRows.firstIndex { KeyboardFocus.isFocused($0, in: window) }
        guard let current else { return focusSearch() }
        guard let next = KeyboardFocus.step(from: current, delta: delta, count: searchResultRows.count) else {
            return focusSearch()
        }
        window?.makeFirstResponder(searchResultRows[next])
        KeyboardFocus.reveal(searchResultRows[next], among: searchResultRows)
    }

    private func focusFirstSearchResult() {
        guard let first = searchResultRows.first else {
            focusNav()
            return
        }
        window?.makeFirstResponder(first)
        KeyboardFocus.reveal(first, among: searchResultRows)
    }

    private func focusSearch() {
        window?.makeFirstResponder(searchField.field)
    }

    private func updateSearch() {
        searchQuery = searchField.text
        let isSearching = !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard isSearching else {
            if isShowingSearchResults { mountDetail(selectedIndex) }
            return
        }
        guard mountedIndex != nil else {
            mountSearchResults()
            return
        }
        switch navigation(passingShortcuts: false) {
        case .blocked:
            return
        case .confirm:
            leave { [weak self] in self?.mountSearchResults() }
        case .deferShortcuts, .select:
            mountSearchResults()
        }
    }

    private func escapeSearch() {
        switch SettingsSearchEscape.decision(for: searchQuery) {
        case .close:
            cancel()
        case .clear:
            searchField.setText("")
            updateSearch()
            focusSearch()
        }
    }

    private func installChrome(for section: SettingsSection, in stack: NSStackView) {
        let header = section.detailHeaderView ?? FormCard.insetRow(ModalHeader(title: section.detailTitle))
        detailHeader = header
        stack.insertArrangedSubview(header, at: 0)
        let headingHeight = Self.navPadding + ChromeMetrics.Height.control + Self.navPadding
        header.heightAnchor.constraint(equalToConstant: headingHeight).isActive = true
        header.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        guard let footer = section.detailFooter else { return }
        let divider = Divider()
        let actionBar = FormCard.insetRow(footer)
        detailFooterViews = [divider, actionBar]
        stack.addArrangedSubview(divider)
        stack.addArrangedSubview(actionBar)
        divider.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        actionBar.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    private func updateDetailChrome(for section: SettingsSection) {
        guard mountedIndex == sections.firstIndex(where: { $0 === section }), let detailStack else { return }
        for view in [detailHeader].compactMap({ $0 }) + detailFooterViews {
            detailStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        detailFooterViews = []
        installChrome(for: section, in: detailStack)
    }

    private func moveNav(_ delta: Int, wrap: Bool = false) {
        let current = navRows.firstIndex { KeyboardFocus.isFocused($0, in: window) }
        guard let next = KeyboardFocus.step(from: current, delta: delta, count: navRows.count, wrap: wrap)
        else { return }
        requestSection(next, entersDetail: false, arrow: !wrap)
    }

    private func releaseNav() {
        guard selectedIndex != mountedIndex else { return }
        navIntent.released(on: sections[selectedIndex].landing) { [weak self] in
            self?.mountPendingDetail()
        }
    }

    // A held arrow outpaces both a slide and a detail build, so the mark moves in place and the detail waits for the key to lift.
    private func repeatNav(_ delta: Int) {
        guard navigation(passingShortcuts: false) == .select else { return }
        let current = navRows.firstIndex { KeyboardFocus.isFocused($0, in: window) }
        guard let next = KeyboardFocus.step(from: current, delta: delta, count: navRows.count, wrap: false)
        else { return }
        navFillSlide.placeInPlace { markSection(next) }
    }

    // A hold's key-up never arrives once focus or the key window moves away, so the pending section shows then.
    private func navFocusChanged() {
        guard !isMarking, !navFillSlide.holdsKeyboardFocus else { return }
        mountPendingDetail()
    }

    override func leave(through exit: @escaping () -> Void) {
        guard !isDismissing, !isBusy, !isShowingOverlaidCard else { return }
        guard hasUnsavedChanges else { return exit() }
        ask(.unsavedChanges) { if $0 { exit() } }
    }

    func cancelPendingQuestion() { question?.decline() }

    func ask(_ prompt: ConfirmPrompt, then answer: @escaping (Bool) -> Void) {
        guard !isShowingOverlaidCard, let stack = detailStack else { return }
        let previous = focusedView
        let selection = (window?.firstResponder as? NSTextView)?.selectedRange()
        let question = SettingsQuestion(prompt) { [weak self, weak previous] accepted in
            guard let self else { return }
            self.question?.removeFromSuperview()
            self.question = nil
            self.detailFooterViews.last?.isHidden = false
            if !accepted { self.refocus(previous, selecting: selection) }
            answer(accepted)
        }
        self.question = question
        detailFooterViews.last?.isHidden = true
        stack.addArrangedSubview(question)
        question.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        question.focusCancel()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        guard let question, let hit, !hit.isDescendant(of: question) else { return hit }
        return self
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let question {
            if KeyboardFocus.key(for: event) == .escape {
                question.decline()
                return true
            }
            return question.performKeyEquivalent(with: event)
        }
        if KeyboardFocus.key(for: event) == .escape,
            !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            escapeSearch()
            return true
        }
        if !isShowingOverlaidCard, let mountedIndex {
            var handled = false
            _ = ModalEscape.handle(event, in: window, dismissing: isDismissing) {
                handled = self.sections[mountedIndex].handleEscape()
            }
            if handled { return true }
        }
        return super.performKeyEquivalent(with: event)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        resignKeyObserver.map(NotificationCenter.default.removeObserver)
        resignKeyObserver = window.map { window in
            NotificationCenter.default.addObserver(
                forName: NSWindow.didResignKeyNotification, object: window, queue: nil
            ) { [weak self] _ in MainActor.assumeIsolated { self?.mountPendingDetail() } }
        }
    }

    private func mountPendingDetail() {
        guard !isDismissing, !isTornDown, !isShowingSearchResults, selectedIndex != mountedIndex else { return }
        mountDetail(selectedIndex)
    }

    private func enterDetail() {
        mountPendingDetail()
        guard let first = sections[selectedIndex].detailStops().first else { return }
        window?.makeFirstResponder(first)
    }

    private func focusNav() {
        guard navRows.indices.contains(selectedIndex) else { return }
        window?.makeFirstResponder(navRows[selectedIndex])
    }

    private func focusSearchTabForward() {
        if isShowingSearchResults { focusFirstSearchResult() } else { focusNav() }
    }

    private func focusNavTail() {
        if isShowingSearchResults {
            window?.makeFirstResponder(navRows.last)
            return
        }
        guard mountedIndex == navRows.count - 1 else {
            requestSection(navRows.count - 1, entersDetail: false)
            return
        }
        window?.makeFirstResponder(navRows.last)
    }
}
