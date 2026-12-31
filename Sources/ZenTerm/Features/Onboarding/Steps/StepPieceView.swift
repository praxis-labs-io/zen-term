import AppKit

// The right card's frame: a column from the top with room before its legend, and an optional note at the foot.
final class StepPieceView: NSView {
    init(_ column: [NSView], legend: NSView? = nil, note: String? = nil) {
        super.init(frame: .zero)
        let insets = ChromeMetrics.StepCards.pieceInsets
        let rows = column + [legend].compactMap { $0 }
        let stack = NSStackView(views: rows)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = ChromeMetrics.Spacing.s6
        if let last = column.last, legend != nil { stack.setCustomSpacing(ChromeMetrics.Spacing.s20, after: last) }
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate(
            [
                stack.topAnchor.constraint(equalTo: topAnchor, constant: insets.top),
                stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: insets.left),
                stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -insets.right),
                stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -insets.bottom),
            ] + rows.map { $0.widthAnchor.constraint(equalTo: stack.widthAnchor) })
        if let note { place(note) }
    }

    init(scrolling list: NSView, note: String) {
        super.init(frame: .zero)
        let insets = ChromeMetrics.StepCards.pieceInsets
        let scroll = FadingScrollView(document: list)
        list.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor, constant: insets.top),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: insets.left),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -insets.right),
            scroll.bottomAnchor.constraint(equalTo: place(note).topAnchor, constant: -ChromeMetrics.Spacing.s12),
            list.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            list.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            list.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
        ])
    }

    @discardableResult
    private func place(_ note: String) -> NSView {
        let label = EmptyStateLabel(note)
        addSubview(label)
        let insets = ChromeMetrics.StepCards.pieceInsets
        let indent = ChromeMetrics.Spacing.controlInset
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: insets.left + indent),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -insets.right - indent),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -insets.bottom),
        ])
        return label
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}
