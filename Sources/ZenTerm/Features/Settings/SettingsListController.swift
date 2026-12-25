import AppKit

final class SettingsListController {
    let rowsStack = NSStackView()
    let fillSlide: RowFillSlide
    private(set) var rows: [SettingsFocusRow] = []
    var addButton: AppButton? { didSet { wireAddButton() } }
    private let flushSingleRow: Bool
    private var detailScroll: NSScrollView?
    private weak var group: SettingsGroup?
    private var groupViewportConstraint: NSLayoutConstraint?
    private var isReordering = false
    var onExitToNav: (() -> Void)?
    var onReorder: ((_ row: SettingsFocusRow, _ delta: Int, _ completion: @escaping (Bool) -> Void) -> Void)? {
        didSet { for row in rows { wire(row) } }
    }

    init(addButton: AppButton? = nil, flushSingleRow: Bool = false) {
        self.flushSingleRow = flushSingleRow
        self.addButton = addButton
        fillSlide = RowFillSlide(host: rowsStack)
        rowsStack.orientation = .vertical
        rowsStack.alignment = .centerX
        rowsStack.spacing = ChromeMetrics.Spacing.s2
        rowsStack.translatesAutoresizingMaskIntoConstraints = false
        wireAddButton()
    }

    private func wireAddButton() {
        guard let button = addButton else { return }
        button.onArrowUp = { [weak self, weak button] in self?.moveFocus(from: button, delta: -1) }
        button.onArrowLeft = { [weak self] in self?.onExitToNav?() }
        button.onTab = { [weak self, weak button] in self?.moveTab(from: button, delta: 1) }
        button.onBacktab = { [weak self, weak button] in self?.moveTab(from: button, delta: -1) }
    }

    func makeDetailView() -> NSView {
        // The viewport constraint must stay with the scroll view when rows refresh before a return visit.
        if let detailScroll { return detailScroll }
        let group = SettingsGroup()
        self.group = group
        group.contentStack.addArrangedSubview(rowsStack)
        rowsStack.widthAnchor.constraint(equalTo: group.contentStack.widthAnchor).isActive = true
        let host = NSStackView(views: [group])
        host.orientation = .vertical
        host.alignment = .centerX
        host.translatesAutoresizingMaskIntoConstraints = false
        group.widthAnchor.constraint(equalTo: host.widthAnchor).isActive = true
        let scroll = SettingsDetail.scroll(for: host, outset: SettingsDetail.listOutset)
        detailScroll = scroll
        groupViewportConstraint = group.heightAnchor.constraint(
            greaterThanOrEqualTo: scroll.contentView.heightAnchor,
            constant: -(SettingsDetail.scrollInsets.top + SettingsDetail.scrollInsets.bottom))
        updateEmptyLayout()
        return scroll
    }

    func detailStops() -> [NSView] { rows + [addButton].compactMap { $0 } }

    func replaceRows(_ next: [SettingsFocusRow], extras: [NSView] = []) {
        for arrangedSubview in rowsStack.arrangedSubviews { arrangedSubview.removeFromSuperview() }
        rows = next
        for extra in extras {
            rowsStack.addArrangedSubview(extra)
            SettingsDetail.pinToListContent(extra, in: rowsStack)
        }
        for row in next {
            rowsStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: rowsStack.widthAnchor).isActive = true
            fillSlide.adopt(row)
            wire(row)
        }
        updateEmptyLayout()
    }

    private func updateEmptyLayout() {
        let emptyState = rowsStack.arrangedSubviews.compactMap { $0 as? SettingsEmptyState }.first
        group?.isFilled = emptyState == nil
        if flushSingleRow { group?.setFlush(rows.count == 1) }
        groupViewportConstraint?.isActive = emptyState != nil
    }

    func wire(_ row: SettingsFocusRow) {
        row.onArrowUp = { [weak self, weak row] in self?.moveFocus(from: row, delta: -1) }
        row.onArrowDown = { [weak self, weak row] in self?.moveFocus(from: row, delta: 1) }
        row.onMoveUp = onReorder == nil ? nil : { [weak self, weak row] in self?.move(row, delta: -1) }
        row.onMoveDown = onReorder == nil ? nil : { [weak self, weak row] in self?.move(row, delta: 1) }
        row.onTab = { [weak self, weak row] in self?.moveTab(from: row, delta: 1) }
        row.onBacktab = { [weak self, weak row] in self?.moveTab(from: row, delta: -1) }
        row.onExitToNav = { [weak self] in self?.onExitToNav?() }
    }

    func move(_ row: SettingsFocusRow?, delta: Int) {
        guard !isReordering, let row, let onReorder,
            let index = rows.firstIndex(where: { $0 === row }), rows.indices.contains(index + delta)
        else { return }
        isReordering = true
        onReorder(row, delta) { [weak self] saved in
            self?.isReordering = false
            _ = saved
        }
    }

    func moveFocus(from view: NSView?, delta: Int) {
        guard let view else { return }
        let stops = detailStops()
        guard let anchor = stops.firstIndex(where: { $0 === view }) else { return }
        SettingsDetail.moveFocus(stops: stops, from: anchor, delta: delta, holding: fillSlide) { $0 }
    }

    func moveTab(from view: NSView?, delta: Int) {
        guard let view else { return }
        let stops = detailStops()
        guard let anchor = stops.firstIndex(where: { $0 === view }) else { return }
        if delta < 0, anchor == 0 {
            onExitToNav?()
            return
        }
        SettingsDetail.moveFocus(stops: stops, from: anchor, delta: delta, wrap: true, holding: fillSlide) { $0 }
    }
}
