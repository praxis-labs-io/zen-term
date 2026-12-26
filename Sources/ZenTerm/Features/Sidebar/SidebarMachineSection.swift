import AppKit
import TerminalKit
import WorktreeKit

// One machine's caption, fold chevron and trailing slot over its workspace or agent rows, which fold to the current one.
final class SidebarMachineSection: NSView {
    let machine: String?
    let rowStack = NSStackView()
    private let caption = SectionCaption(SidebarSectionItem.workspacesTitle)
    private let chevron: IconButton
    private let addButton: IconButton?
    private var stateButton: IconButton?
    private var stateAction: MachineAction?
    private let connecting = Spinner()
    private let clip = NSView()
    private let notice = EmptyStateLabel("")
    private let noticeRow = NSView()
    private var openHeight: NSLayoutConstraint?
    private lazy var captionCenter = caption.centerYAnchor.constraint(
        equalTo: topAnchor, constant: SidebarView.captionHeight / 2)
    private var foldHeight: NSLayoutConstraint?
    private var lift: NSLayoutConstraint?
    private weak var foldTarget: ListRow?
    private var foldGeneration = 0
    private var item: SidebarSectionItem?
    private(set) var isFolded = false
    // Under a Workspaces or Agents caption, the machine's name reads faint and sits low, with its rows.
    var isSubheading = false {
        didSet {
            guard isSubheading != oldValue else { return }
            captionCenter.constant = isSubheading ? SidebarView.subheadingCenterY : SidebarView.captionHeight / 2
            if foldHeight?.isActive != true { showRows() }
        }
    }
    var onFold: (_ key: String, _ folded: Bool) -> Void = { _, _ in }
    var onAction: (MachineAction) -> Void = { _ in }
    var onSecondaryClick: (NSPoint) -> Void = { _ in }

    init(machine: String?, addButton: IconButton?) {
        self.machine = machine
        self.addButton = addButton
        chevron = IconButton(
            symbol: "chevron.down", size: NSSize(width: ChromeMetrics.Height.xs, height: ChromeMetrics.Height.xs),
            pointSize: ChromeMetrics.Icon.xs, accessibilityLabel: "", restInk: .faint, onClick: {})
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        chevron.onClick = { [weak self] in self?.toggleFold(animated: self?.window != nil) }
        connecting.isHidden = true
        connecting.setAccessibilityElement(true)
        connecting.setAccessibilityRole(.progressIndicator)
        connecting.setAccessibilityLabel(TerminalKit.Machine.State.connecting.word)
        rowStack.orientation = .vertical
        rowStack.alignment = .leading
        rowStack.spacing = 0
        rowStack.translatesAutoresizingMaskIntoConstraints = false
        clip.translatesAutoresizingMaskIntoConstraints = false
        clip.wantsLayer = true
        clip.layer?.masksToBounds = true
        caption.lineBreakMode = .byTruncatingTail
        caption.maximumNumberOfLines = 1
        caption.cell?.truncatesLastVisibleLine = true
        caption.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        caption.translatesAutoresizingMaskIntoConstraints = false
        noticeRow.translatesAutoresizingMaskIntoConstraints = false
        noticeRow.addSubview(notice)
        clip.addSubview(rowStack)
        for view in [caption, chevron, clip, connecting] + (addButton.map { [$0] } ?? []) {
            addSubview(view)
        }
        installConstraints()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func installConstraints() {
        let openHeight = clip.heightAnchor.constraint(equalTo: rowStack.heightAnchor)
        let foldHeight = clip.heightAnchor.constraint(equalToConstant: 0)
        foldHeight.priority = .defaultHigh + 249
        let lift = rowStack.topAnchor.constraint(equalTo: clip.topAnchor)
        self.openHeight = openHeight
        self.foldHeight = foldHeight
        self.lift = lift
        let trailingInset = SidebarView.trailingColumnInset + SidebarFooter.buttonSize.width / 2
        NSLayoutConstraint.activate([
            caption.leadingAnchor.constraint(equalTo: leadingAnchor, constant: SidebarView.captionLeading),
            captionCenter,
            chevron.leadingAnchor.constraint(equalTo: caption.trailingAnchor),
            chevron.centerYAnchor.constraint(equalTo: caption.centerYAnchor),
            chevron.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -trailingInset),
            connecting.centerXAnchor.constraint(equalTo: trailingAnchor, constant: -SidebarView.trailingColumnInset),
            connecting.centerYAnchor.constraint(equalTo: caption.centerYAnchor),
            clip.topAnchor.constraint(equalTo: topAnchor, constant: SidebarView.captionHeight),
            clip.leadingAnchor.constraint(equalTo: leadingAnchor, constant: SidebarView.padding),
            clip.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -SidebarView.padding),
            clip.bottomAnchor.constraint(equalTo: bottomAnchor),
            clip.heightAnchor.constraint(greaterThanOrEqualToConstant: 0),
            openHeight,
            lift,
            rowStack.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            rowStack.trailingAnchor.constraint(equalTo: clip.trailingAnchor),
            noticeRow.heightAnchor.constraint(greaterThanOrEqualToConstant: ChromeMetrics.Height.control),
            notice.topAnchor.constraint(greaterThanOrEqualTo: noticeRow.topAnchor, constant: ChromeMetrics.Spacing.s6),
            noticeRow.bottomAnchor.constraint(
                greaterThanOrEqualTo: notice.bottomAnchor, constant: ChromeMetrics.Spacing.s6),
            notice.leadingAnchor.constraint(
                equalTo: noticeRow.leadingAnchor, constant: ChromeMetrics.Spacing.controlInset),
            notice.trailingAnchor.constraint(
                lessThanOrEqualTo: noticeRow.trailingAnchor, constant: -ChromeMetrics.Spacing.controlInset),
            notice.centerYAnchor.constraint(equalTo: noticeRow.centerYAnchor),
        ])
        if let addButton {
            NSLayoutConstraint.activate([
                addButton.centerXAnchor.constraint(equalTo: trailingAnchor, constant: -SidebarView.trailingColumnInset),
                addButton.centerYAnchor.constraint(equalTo: caption.centerYAnchor),
            ])
        }
    }

    // The caption is a text field, which would keep a click on the name from the heading around it.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === caption ? self : hit
    }

    override func mouseDown(with event: NSEvent) {
        guard event.modifierFlags.contains(.control), takesSecondaryClick(event) else {
            return super.mouseDown(with: event)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        if !takesSecondaryClick(event) { super.rightMouseDown(with: event) }
    }

    // A right-click the rows leave climbs here too, and only one on the heading is about the machine.
    private func takesSecondaryClick(_ event: NSEvent) -> Bool {
        guard !clip.frame.contains(convert(event.locationInWindow, from: nil)) else { return false }
        onSecondaryClick(event.locationInWindow)
        return true
    }

    func apply(_ item: SidebarSectionItem) {
        self.item = item
        caption.text = item.title
        caption.ink = item.isOffline || isSubheading ? .faint : .subtle
        chevron.isHidden = item.foldKey == nil
        chevron.setLabel(item.isFolded ? "Unfold \(item.title)" : "Fold \(item.title)")
        let trailing = item.trailing
        addButton?.isHidden = trailing != .add
        connecting.isHidden = trailing != .connecting
        connecting.isSpinning = trailing == .connecting
        if case .action(let action) = trailing { showState(action) } else { showState(nil) }
        notice.stringValue = item.notice ?? ""
        if item.notice == nil {
            if noticeRow.superview != nil { rowStack.removeArrangedSubview(noticeRow) }
            noticeRow.removeFromSuperview()
        } else if noticeRow.superview == nil {
            rowStack.addArrangedSubview(noticeRow)
            noticeRow.widthAnchor.constraint(equalTo: rowStack.widthAnchor).isActive = true
        }
        if item.isFolded != isFolded { fold(item.isFolded, animated: false) }
        if isFolded, foldHeight?.isActive == true, rows.first(where: \.isCurrent) !== foldTarget {
            fold(true, animated: false)
        }
        if foldHeight?.isActive != true { showRows() }
    }

    override func layout() {
        super.layout()
        guard let layer = chevron.layer, !Motion.isRunning(on: layer, keyPath: "sublayerTransform") else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.sublayerTransform = Motion.foldTurn(isFolded, in: layer.bounds)
        CATransaction.commit()
    }

    var rows: [ListRow] { rowStack.arrangedSubviews.compactMap { $0 as? ListRow } }

    private func toggleFold(animated: Bool) {
        guard let key = item?.foldKey else { return }
        fold(!isFolded, animated: animated)
        onFold(key, isFolded)
    }

    // In flight every row stays laid out, so the rows close under the caption and the clip around the active row.
    private func fold(_ folded: Bool, animated: Bool) {
        guard let openHeight, let foldHeight, let lift else { return }
        chevron.setLabel(folded ? "Unfold \(caption.text)" : "Fold \(caption.text)")
        foldGeneration &+= 1
        let generation = foldGeneration
        let atRest = openHeight.isActive
        if atRest {
            layoutSubtreeIfNeeded()
            foldHeight.constant = clip.frame.height
            openHeight.isActive = false
            foldHeight.isActive = true
        }
        isFolded = folded
        let active = rows.first { $0.isCurrent }
        foldTarget = active
        if !folded {
            showRows()
            layoutSubtreeIfNeeded()
            if atRest { lift.constant = -offset(of: active) }
        }
        let target = folded ? active?.frame.height ?? 0 : rowStack.fittingSize.height
        Motion.fold(
            foldHeight, to: target, lifting: lift, by: folded ? -offset(of: active) : 0, turning: chevron,
            folded: folded, animated: animated
        ) { [weak self] in
            guard let self, self.foldGeneration == generation else { return }
            showRows()
            lift.constant = 0
            foldHeight.isActive = false
            openHeight.isActive = true
        }
    }

    private func offset(of row: ListRow?) -> CGFloat {
        guard let row else { return 0 }
        return rowStack.isFlipped ? row.frame.minY : rowStack.bounds.height - row.frame.maxY
    }

    func shows(_ row: ListRow) -> Bool { !isFolded || row.isCurrent }

    var holdsVisibleFlightHomes: Bool { !isFolded && foldHeight?.isActive != true }

    private func showRows() {
        for row in rows { row.isHidden = !shows(row) }
        noticeRow.isHidden = isFolded
        let isEmpty = rowStack.arrangedSubviews.allSatisfy(\.isHidden)
        rowStack.edgeInsets.top = isSubheading && !isFolded && !isEmpty ? SidebarView.subheadingGap : 0
    }

    // A button's glyph is fixed when it is made, so a new action takes a new button.
    private func showState(_ action: MachineAction?) {
        guard action != stateAction else { return }
        stateAction = action
        stateButton?.removeFromSuperview()
        stateButton = action.map { action in
            let look = Self.look(of: action)
            let button = IconButton(
                symbol: look.symbol, size: SidebarFooter.buttonSize, accessibilityLabel: look.tooltip
            ) { [weak self] in self?.onAction(action) }
            addSubview(button)
            NSLayoutConstraint.activate([
                button.centerXAnchor.constraint(equalTo: trailingAnchor, constant: -SidebarView.trailingColumnInset),
                button.centerYAnchor.constraint(equalTo: caption.centerYAnchor),
            ])
            return button
        }
    }

    // The caption names the machine, so the tooltip is the action alone.
    static func look(of action: MachineAction) -> (symbol: String, tooltip: String) {
        switch action {
        case .reconnect: ("arrow.clockwise", "Reconnect")
        case .logIn: ("lock", "Log in")
        case .update: ("square.and.arrow.down", "Update")
        }
    }

    var chevronForTesting: IconButton { chevron }
    var navRowsForTesting: [NavRow] { rows.compactMap { $0 as? NavRow } }
    var stateButtonForTesting: IconButton? { stateButton }
    var isConnectingForTesting: Bool { !connecting.isHidden && connecting.isSpinning }
    var addButtonForTesting: IconButton? { addButton }
    var captionForTesting: String { caption.text }
    var noticeForTesting: String? { noticeRow.superview == nil ? nil : notice.stringValue }
    var clipHeightForTesting: CGFloat { clip.frame.height }
    var foldIsInFlightForTesting: Bool { foldHeight?.isActive == true }
    func toggleFoldAnimatedForTesting() { toggleFold(animated: true) }
}
