import AppKit

final class OnboardingFoldersView: NSView {
    private typealias Address = OnboardingWorkspaceList.Address
    private typealias Row = OnboardingWorkspaceList.Row
    private let caption = SectionCaption("Your projects")
    private let note = EmptyStateLabel("You can add more any time from the workspace picker.")
    private let loading = EmptyStateLabel("Loading workspaces…")
    private let scroll = FadingScrollView()
    private let column = NSStackView()
    private let choose = AppButton(title: "Choose…", variant: .muted)
    private let addRow: ListRow
    private let remove: (Address) -> Void
    private var records: [(address: Address, row: ListRow, remove: AppButton?)] = []
    private var rendered: [Row]?

    var focusStops: [NSView] { records.compactMap(\.remove) + [choose] }

    init(choose pick: @escaping (NSWindow?) -> Void, remove: @escaping (OnboardingWorkspaceList.Address) -> Void) {
        self.remove = remove
        addRow = FolderRow(Self.addContent(hasFolders: false)) {}
        super.init(frame: .zero)
        choose.isKeyboardFocusable = true
        choose.onTap = { [weak self] in pick(self?.window) }
        addRow.accessories = [choose]
        addRow.onChoose = { [weak choose] in
            guard choose?.isEnabled == true else { return }
            choose?.onTap()
        }
        assemble()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func assemble() {
        scroll.contentView = FlippedClipView()
        scroll.drawsBackground = false
        let document = FlippedView()
        document.translatesAutoresizingMaskIntoConstraints = false
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = ChromeMetrics.Spacing.s6
        column.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = document
        document.addSubview(column)
        for view in [caption, scroll, note] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        let insets = ChromeMetrics.StepCards.pieceInsets
        let gap = ChromeMetrics.Spacing.s12
        NSLayoutConstraint.activate([
            caption.topAnchor.constraint(equalTo: topAnchor, constant: insets.top),
            caption.leadingAnchor.constraint(equalTo: scroll.leadingAnchor),
            scroll.topAnchor.constraint(equalTo: caption.bottomAnchor, constant: ChromeMetrics.Spacing.s6),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: insets.left),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -insets.right),
            scroll.bottomAnchor.constraint(equalTo: note.topAnchor, constant: -gap),
            note.leadingAnchor.constraint(equalTo: scroll.leadingAnchor, constant: ChromeMetrics.Spacing.controlInset),
            note.trailingAnchor.constraint(lessThanOrEqualTo: scroll.trailingAnchor),
            note.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -insets.bottom),
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            column.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            column.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            column.topAnchor.constraint(equalTo: document.topAnchor),
            column.bottomAnchor.constraint(equalTo: document.bottomAnchor),
        ])
    }

    func render(_ list: OnboardingWorkspaceList, isFinishing: Bool) {
        choose.isEnabled = !isFinishing
        if rendered != list.rows || loading.superview == nil && list.isLoading
            || loading.superview != nil && !list.isLoading
        {
            replaceRows(list)
        }
        for button in records.compactMap(\.remove) { button.isEnabled = !isFinishing }
    }

    private func replaceRows(_ list: OnboardingWorkspaceList) {
        let focused = records.first { $0.remove != nil && $0.remove === window?.firstResponder }?.address
        let origin = scroll.contentView.bounds.origin
        rendered = list.rows
        for view in column.arrangedSubviews { view.removeFromSuperview() }
        records = list.rows.map { row in
            let button = row.isChosen ? removeButton(for: row) : nil
            let content = Self.content(for: row)
            let view = FolderRow(content, accessories: [button].compactMap { $0 }) {}
            view.setAccessibilityLabel(
                [content.title, content.titleSuffix, content.subtitle, content.note].compactMap { $0 }
                    .joined(separator: ", "))
            if let button {
                view.onChoose = { [weak button] in
                    guard button?.isEnabled == true else { return }
                    button?.onTap()
                }
            } else {
                view.setAccessibilityRole(.staticText)
            }
            return (row.address, view, button)
        }
        addRow.render(Self.addContent(hasFolders: !list.rows.isEmpty))
        let rows: [NSView] = records.map(\.row) + [addRow]
        for view in rows + (list.isLoading ? [loading] : []) {
            column.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        }
        guard window != nil else { return }
        layoutSubtreeIfNeeded()
        scroll.contentView.scroll(to: origin)
        scroll.reflectScrolledClipView(scroll.contentView)
        if let focused {
            let button = records.first { $0.address == focused }?.remove ?? choose
            window?.makeFirstResponder(button)
            scroll.reveal(button)
        }
    }

    private func removeButton(for row: Row) -> AppButton {
        let isOpen = row.state == .open
        let button = AppButton(title: isOpen ? "Undo Choice" : "Remove", variant: .quietLink)
        button.isKeyboardFocusable = true
        button.setAccessibilityLabel(isOpen ? "Undo choice of \(row.name)" : "Remove \(row.name)")
        button.onTap = { [remove] in remove(row.address) }
        return button
    }

    private static func content(for row: Row) -> ListRow.Content {
        let path = row.machine == nil ? PathDisplay.abbreviatingHome(row.address.path) : row.address.path
        let machine = MachineWorkspaces.title(of: row.machine)
        let state =
            switch row.state {
            case .open: "Open"
            case .closed: "Closed"
            case .pending: "Selected"
            }
        return ListRow.Content(
            title: row.name, subtitle: path, subtitleTruncation: .byTruncatingMiddle, subtitleFace: .mono,
            note: state, titleSuffix: machine, leading: .symbol("folder"))
    }

    private static func addContent(hasFolders: Bool) -> ListRow.Content {
        ListRow.Content(
            title: hasFolders ? "Add another folder" : "Add a folder",
            subtitle: "It opens as a workspace.", leading: .symbol("plus"))
    }

}

private final class FolderRow: ListRow {
    override var restingFill: NSColor {
        let fill = super.restingFill
        return fill.alphaComponent > 0 ? fill : Theme.current.chrome.fill(alpha: ChromeTheme.settingsGroup)
    }
}
