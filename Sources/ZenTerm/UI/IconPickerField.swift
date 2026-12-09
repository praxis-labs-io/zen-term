import AppKit

final class IconPickerField: PickerAnchor {
    private(set) var selected: String
    var onChange: ((String) -> Void)?

    private let glyph = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private(set) var grid: IconGrid
    private var cells: [IconButton] = []

    private static let cellSize = ChromeMetrics.Height.lg
    private static let cellSpacing: CGFloat = ChromeMetrics.Spacing.s4
    private static let headerHeight: CGFloat = ChromeMetrics.Height.xs
    private static let sectionGap: CGFloat = ChromeMetrics.Spacing.s12

    var cellCountForTesting: Int { cells.count }
    var highlightedCellForTesting: NSView? { cells.indices.contains(grid.highlighted) ? cells[grid.highlighted] : nil }

    init(selected: String) {
        let initial = selected.isEmpty ? IconCatalog.defaultSymbol : selected
        grid = IconGrid(including: initial)
        self.selected = initial
        super.init(style: .field)

        glyph.translatesAutoresizingMaskIntoConstraints = false
        glyph.setContentHuggingPriority(.required, for: .horizontal)
        nameLabel.font = ChromeType.font(.body)
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.translatesAutoresizingMaskIntoConstraints = false

        addSubview(glyph)
        addSubview(nameLabel)
        NSLayoutConstraint.activate([
            glyph.leadingAnchor.constraint(equalTo: leadingAnchor, constant: ChromeMetrics.Spacing.controlInset),
            glyph.centerYAnchor.constraint(equalTo: centerYAnchor),
            glyph.widthAnchor.constraint(equalToConstant: ChromeMetrics.Icon.slot),
            nameLabel.leadingAnchor.constraint(equalTo: glyph.trailingAnchor, constant: ChromeMetrics.Spacing.s8),
            nameLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            contentTrailingAnchor.constraint(
                greaterThanOrEqualTo: nameLabel.trailingAnchor, constant: ChromeMetrics.Spacing.s6),
        ])
        renderClosed()
        restyle()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func reapplyTheme() {
        super.reapplyTheme()
        renderClosed()
        guard popover.isOpen else { return }
        popover.replace(content: buildGrid())
        refreshHighlight()
        revealHighlight()
    }

    private func renderClosed() {
        glyph.image = IconCatalog.image(selected)
        glyph.contentTintColor = Theme.current.chrome.ink(.normal)
        nameLabel.stringValue = IconCatalog.displayName(selected)
        nameLabel.textColor = Theme.current.chrome.ink(.normal)
    }

    override func resignFirstResponder() -> Bool {
        closeList()
        return super.resignFirstResponder()
    }

    override func listKeyDown(_ key: KeyboardFocus.Key?) {
        switch key {
        case .left: grid.move(-1)
        case .right: grid.move(1)
        case .up: grid.moveVertically(-1)
        case .down: grid.moveVertically(1)
        case .activate: return commit(grid.highlightedSymbol)
        default: return
        }
        refreshHighlight()
        revealHighlight()
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override func closeList() {
        cells = []
        super.closeList()
    }

    override func listDidSelfClose() {
        cells = []
        super.listDidSelfClose()
    }

    override func openList() {
        guard !popover.isOpen, window?.contentView != nil else { return }
        grid.open(on: selected)
        popover.open(content: buildGrid())
        refreshHighlight()
        restyle()
    }

    private func buildGrid() -> NSStackView {
        cells = []

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = Self.cellSpacing
        stack.translatesAutoresizingMaskIntoConstraints = false

        var previousRow: NSView?
        for (sectionIndex, section) in grid.sections.enumerated() {
            let header = Self.sectionHeader(section.title)
            stack.addArrangedSubview(header)
            if sectionIndex > 0, let previousRow {
                stack.setCustomSpacing(Self.sectionGap, after: previousRow)
            }
            var row: NSStackView?
            for (index, symbol) in section.symbols.enumerated() {
                if index % IconGrid.columns == 0 {
                    let newRow = NSStackView()
                    newRow.orientation = .horizontal
                    newRow.spacing = Self.cellSpacing
                    stack.addArrangedSubview(newRow)
                    row = newRow
                }
                let cell = IconButton(
                    symbol: symbol, size: NSSize(width: Self.cellSize, height: Self.cellSize),
                    pointSize: ChromeMetrics.Icon.md, accessibilityLabel: IconCatalog.displayName(symbol)
                ) { [weak self] in self?.commit(symbol) }
                row?.addArrangedSubview(cell)
                cells.append(cell)
            }
            previousRow = row
        }
        return stack
    }

    private static func sectionHeader(_ title: String) -> NSTextField {
        let label = SectionCaption(title)
        label.heightAnchor.constraint(equalToConstant: headerHeight).isActive = true
        return label
    }

    private func refreshHighlight() {
        for (index, cell) in cells.enumerated() {
            cell.isActive = index == grid.highlighted
            cell.layer?.cornerRadius = ChromeMetrics.Radius.control
        }
    }

    private func revealHighlight() {
        guard cells.indices.contains(grid.highlighted) else { return }
        popover.reveal(cells[grid.highlighted])
    }

    private func commit(_ symbol: String?) {
        guard let symbol else { return }
        selected = symbol
        renderClosed()
        closeList()
        window?.makeFirstResponder(self)
        onChange?(symbol)
    }
}
