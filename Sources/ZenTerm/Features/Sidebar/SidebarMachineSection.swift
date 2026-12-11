import AppKit

// One machine's caption, fold chevron and trailing button over its workspace rows, which fold to the active one.
final class SidebarMachineSection: NSView {
    let machine: String?
    let rowStack = NSStackView()
    // This machine's agents, below its workspaces, while the sidebar lists more than one machine. They fold with them.
    let agentStack = NSStackView()
    private let body = NSView()
    private var agentGap: NSLayoutConstraint?
    private let caption = SectionCaption(SidebarSectionItem.workspacesTitle)
    // The state word sits outside the name's field, so a long name truncates and the state still shows.
    private let stateCaption = SectionCaption("")
    private lazy var captionRow = NSStackView(views: [caption, stateCaption])
    private let chevron: IconButton
    private let addButton: IconButton?
    private let actionButton = AppButton(variant: .quietLink)
    private let clip = NSView()
    private let notice = EmptyStateLabel("")
    private let noticeRow = NSView()
    private var openHeight: NSLayoutConstraint?
    private var foldHeight: NSLayoutConstraint?
    private var lift: NSLayoutConstraint?
    private weak var foldTarget: NavRow?
    private var foldGeneration = 0
    private var item: SidebarSectionItem?
    private(set) var isFolded = false
    var onFold: (_ key: String, _ folded: Bool) -> Void = { _, _ in }
    var onAction: (MachineAction) -> Void = { _ in }

    init(machine: String?, addButton: IconButton?) {
        self.machine = machine
        self.addButton = addButton
        chevron = IconButton(
            symbol: "chevron.down", size: NSSize(width: ChromeMetrics.Height.xs, height: ChromeMetrics.Height.xs),
            pointSize: ChromeMetrics.Icon.xs, accessibilityLabel: "", restInk: .faint, onClick: {})
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        chevron.onClick = { [weak self] in self?.toggleFold(animated: self?.window != nil) }
        actionButton.onTap = { [weak self] in self?.item?.action.map { self?.onAction($0) } }
        actionButton.isHidden = true
        rowStack.orientation = .vertical
        rowStack.alignment = .leading
        rowStack.spacing = 0
        rowStack.translatesAutoresizingMaskIntoConstraints = false
        agentStack.orientation = .vertical
        agentStack.alignment = .leading
        agentStack.spacing = 0
        agentStack.translatesAutoresizingMaskIntoConstraints = false
        clip.translatesAutoresizingMaskIntoConstraints = false
        clip.wantsLayer = true
        clip.layer?.masksToBounds = true
        caption.lineBreakMode = .byTruncatingTail
        caption.maximumNumberOfLines = 1
        caption.cell?.truncatesLastVisibleLine = true
        caption.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        stateCaption.isFaint = true
        stateCaption.isHidden = true
        stateCaption.setContentCompressionResistancePriority(.required, for: .horizontal)
        captionRow.spacing = ChromeMetrics.Spacing.s4
        captionRow.translatesAutoresizingMaskIntoConstraints = false
        noticeRow.translatesAutoresizingMaskIntoConstraints = false
        noticeRow.addSubview(notice)
        body.translatesAutoresizingMaskIntoConstraints = false
        body.addSubview(rowStack)
        body.addSubview(agentStack)
        clip.addSubview(body)
        for view in [captionRow, chevron, clip, actionButton] + (addButton.map { [$0] } ?? []) {
            addSubview(view)
        }
        installConstraints()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func installConstraints() {
        let openHeight = clip.heightAnchor.constraint(equalTo: body.heightAnchor)
        let foldHeight = clip.heightAnchor.constraint(equalToConstant: 0)
        foldHeight.priority = .defaultHigh + 249
        let lift = body.topAnchor.constraint(equalTo: clip.topAnchor)
        self.openHeight = openHeight
        self.foldHeight = foldHeight
        self.lift = lift
        let agentGap = agentStack.topAnchor.constraint(equalTo: rowStack.bottomAnchor)
        self.agentGap = agentGap
        let captionCenter = SidebarView.captionHeight / 2
        let trailingInset = SidebarView.trailingColumnInset + ChromeMetrics.Height.xs / 2
        NSLayoutConstraint.activate([
            captionRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: SidebarView.captionLeading),
            captionRow.centerYAnchor.constraint(equalTo: topAnchor, constant: captionCenter),
            chevron.leadingAnchor.constraint(equalTo: captionRow.trailingAnchor),
            chevron.centerYAnchor.constraint(equalTo: caption.centerYAnchor),
            chevron.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -trailingInset),
            actionButton.leadingAnchor.constraint(greaterThanOrEqualTo: chevron.trailingAnchor),
            actionButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -SidebarView.padding),
            actionButton.centerYAnchor.constraint(equalTo: caption.centerYAnchor),
            clip.topAnchor.constraint(equalTo: topAnchor, constant: SidebarView.captionHeight),
            clip.leadingAnchor.constraint(equalTo: leadingAnchor, constant: SidebarView.padding),
            clip.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -SidebarView.padding),
            clip.bottomAnchor.constraint(equalTo: bottomAnchor),
            body.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            body.trailingAnchor.constraint(equalTo: clip.trailingAnchor),
            rowStack.topAnchor.constraint(equalTo: body.topAnchor),
            agentGap,
            agentStack.leadingAnchor.constraint(equalTo: body.leadingAnchor),
            agentStack.trailingAnchor.constraint(equalTo: body.trailingAnchor),
            agentStack.bottomAnchor.constraint(equalTo: body.bottomAnchor),
            clip.heightAnchor.constraint(greaterThanOrEqualToConstant: 0),
            openHeight,
            lift,
            rowStack.leadingAnchor.constraint(equalTo: body.leadingAnchor),
            rowStack.trailingAnchor.constraint(equalTo: body.trailingAnchor),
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

    func apply(_ item: SidebarSectionItem) {
        self.item = item
        caption.text = item.title
        caption.isFaint = item.isOffline
        stateCaption.text = item.state?.word ?? ""
        stateCaption.isHidden = !item.isOffline || Self.logsIn(item.action)
        chevron.isHidden = item.foldKey == nil
        chevron.setLabel(item.isFolded ? "Unfold \(item.title)" : "Fold \(item.title)")
        addButton?.isHidden = !item.addsWorkspace
        actionButton.isHidden = item.action == nil
        actionButton.setTitle(Self.label(of: item.action))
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

    func refreshAgentGap() {
        agentGap?.constant = agentStack.arrangedSubviews.isEmpty || isFolded ? 0 : ChromeMetrics.Spacing.s8
    }

    var rows: [NavRow] { rowStack.arrangedSubviews.compactMap { $0 as? NavRow } }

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
        let target = folded ? active?.frame.height ?? 0 : body.fittingSize.height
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

    private func offset(of row: NavRow?) -> CGFloat {
        guard let row else { return 0 }
        return rowStack.isFlipped ? row.frame.minY : rowStack.bounds.height - row.frame.maxY
    }

    func shows(_ row: NavRow) -> Bool { !isFolded || row.isCurrent }

    private func showRows() {
        refreshAgentGap()
        for row in rows { row.isHidden = !shows(row) }
        noticeRow.isHidden = isFolded
        agentStack.isHidden = isFolded
    }

    private static func logsIn(_ action: MachineAction?) -> Bool {
        if case .logIn = action { return true }
        return false
    }

    // The caption names the machine, so the action drops it.
    private static func label(of action: MachineAction?) -> String {
        switch action {
        case .logIn: MachineConnection.Action.logIn.title
        case .update: MachineConnection.Action.update.title
        case nil: ""
        }
    }

    var chevronForTesting: IconButton { chevron }
    var actionForTesting: AppButton { actionButton }
    var addButtonForTesting: IconButton? { addButton }
    var captionForTesting: String { caption.text }
    var stateWordForTesting: String? { stateCaption.isHidden ? nil : stateCaption.text }
    var noticeForTesting: String? { noticeRow.superview == nil ? nil : notice.stringValue }
    var clipHeightForTesting: CGFloat { clip.frame.height }
    var foldIsInFlightForTesting: Bool { foldHeight?.isActive == true }
    func toggleFoldAnimatedForTesting() { toggleFold(animated: true) }
}
