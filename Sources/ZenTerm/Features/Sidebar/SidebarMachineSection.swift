import AppKit

// One machine's caption, fold chevron and trailing button over its workspace rows, which fold away under the caption.
final class SidebarMachineSection: NSView, ThemeReapplying {
    let machine: String?
    let rowStack = NSStackView()
    private let caption = SectionCaption(SidebarSectionItem.workspacesTitle)
    // The state word sits outside the name's field, so a long name truncates and the state still shows.
    private let stateCaption = SectionCaption("")
    private lazy var captionRow = NSStackView(views: [caption, stateCaption])
    private let chevron: IconButton
    private let addButton: IconButton?
    private let actionButton = AppButton(variant: .quietLink)
    private let clip = NSView()
    // A folded section holding the active workspace takes its current fill, so you can see where you are.
    private let captionFill = NSView()
    private let notice = EmptyStateLabel("")
    private let noticeRow = NSView()
    private var openHeight: NSLayoutConstraint?
    private var foldHeight: NSLayoutConstraint?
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
        chevron.onClick = { [weak self] in self?.toggleFold() }
        actionButton.onTap = { [weak self] in self?.item?.action.map { self?.onAction($0) } }
        actionButton.isHidden = true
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
        stateCaption.isFaint = true
        stateCaption.isHidden = true
        stateCaption.setContentCompressionResistancePriority(.required, for: .horizontal)
        captionRow.spacing = ChromeMetrics.Spacing.s4
        captionRow.translatesAutoresizingMaskIntoConstraints = false
        noticeRow.translatesAutoresizingMaskIntoConstraints = false
        noticeRow.addSubview(notice)
        clip.addSubview(rowStack)
        captionFill.translatesAutoresizingMaskIntoConstraints = false
        captionFill.wantsLayer = true
        captionFill.layer?.cornerRadius = ChromeMetrics.Radius.control
        captionFill.isHidden = true
        for view in [captionFill, captionRow, chevron, clip, actionButton] + (addButton.map { [$0] } ?? []) {
            addSubview(view)
        }
        installConstraints()
        reapplyTheme()
    }

    func reapplyTheme() {
        captionFill.layer?.backgroundColor = Theme.current.chrome.fill(.active).cgColor
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func installConstraints() {
        let openHeight = clip.heightAnchor.constraint(equalTo: rowStack.heightAnchor)
        let foldHeight = clip.heightAnchor.constraint(equalToConstant: 0)
        foldHeight.priority = .defaultHigh + 249
        self.openHeight = openHeight
        self.foldHeight = foldHeight
        let captionCenter = SidebarView.captionHeight / 2
        let trailingInset = SidebarView.trailingColumnInset + ChromeMetrics.Height.xs / 2
        NSLayoutConstraint.activate([
            captionFill.topAnchor.constraint(equalTo: topAnchor),
            captionFill.heightAnchor.constraint(equalToConstant: SidebarView.captionHeight),
            captionFill.leadingAnchor.constraint(equalTo: leadingAnchor, constant: SidebarView.padding),
            captionFill.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -SidebarView.padding),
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
            clip.heightAnchor.constraint(greaterThanOrEqualToConstant: 0),
            openHeight,
            rowStack.topAnchor.constraint(equalTo: clip.topAnchor),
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

    func apply(_ item: SidebarSectionItem) {
        self.item = item
        caption.text = item.title
        caption.isFaint = item.isOffline
        stateCaption.text = item.state?.word ?? ""
        stateCaption.isHidden = !item.isOffline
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
        captionFill.isHidden = !(item.isFolded && item.rows.contains(where: \.isActive))
    }

    override func layout() {
        super.layout()
        guard let layer = chevron.layer, !Motion.isRunning(on: layer, keyPath: "transform") else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = Motion.foldTurn(isFolded, in: layer.bounds)
        CATransaction.commit()
    }

    var rows: [NavRow] { rowStack.arrangedSubviews.compactMap { $0 as? NavRow } }

    private func toggleFold() {
        guard let key = item?.foldKey else { return }
        fold(!isFolded, animated: window != nil)
        onFold(key, isFolded)
    }

    // At rest open, the clip follows the rows as they change; only a fold in flight or at rest holds a height.
    private func fold(_ folded: Bool, animated: Bool) {
        guard let openHeight, let foldHeight else { return }
        isFolded = folded
        chevron.setLabel(folded ? "Unfold \(caption.text)" : "Fold \(caption.text)")
        foldGeneration &+= 1
        let generation = foldGeneration
        if openHeight.isActive {
            layoutSubtreeIfNeeded()
            foldHeight.constant = clip.frame.height
            openHeight.isActive = false
            foldHeight.isActive = true
        }
        let target = folded ? 0 : rowStack.fittingSize.height
        Motion.fold(foldHeight, to: target, turning: chevron, folded: folded, animated: animated) { [weak self] in
            guard let self, self.foldGeneration == generation, !self.isFolded else { return }
            foldHeight.isActive = false
            openHeight.isActive = true
        }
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
    var holdsActiveForTesting: Bool { !captionFill.isHidden }
    var noticeForTesting: String? { noticeRow.superview == nil ? nil : notice.stringValue }
    var clipHeightForTesting: CGFloat { clip.frame.height }
}
