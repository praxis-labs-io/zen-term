import AppKit

enum FormCard {
    static let maxHeight: CGFloat = 460
    // The action bar sits as close to its rule as the hint footer's keys do, not a full modal inset away.
    static let footerInset = ChromeMetrics.Spacing.s10

    static func verticalStack(_ views: [NSView], spacing: CGFloat) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = spacing
        stack.setHuggingPriority(.defaultLow, for: .horizontal)
        for view in views { view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        return stack
    }

    /// The body's fit constraint stays `.defaultLow`; higher, it squashed captions to zero at the cap.
    static func content(rows: [NSView], footer: NSView, spacing: CGFloat) -> NSStackView {
        let body = NSStackView(views: rows)
        body.orientation = .vertical
        body.alignment = .leading
        body.spacing = spacing
        body.translatesAutoresizingMaskIntoConstraints = false
        for view in rows {
            view.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
        }

        let scroll = SettingsDetail.scroll(for: body, top: ChromeMetrics.Spacing.modalInsets.top)
        scroll.heightAnchor.constraint(
            lessThanOrEqualTo: body.heightAnchor,
            constant: ChromeMetrics.Spacing.modalInsets.top + ChromeMetrics.Spacing.modalInsets.bottom
        ).isActive = true
        let fits = scroll.heightAnchor.constraint(
            equalTo: body.heightAnchor,
            constant: ChromeMetrics.Spacing.modalInsets.top + ChromeMetrics.Spacing.modalInsets.bottom)
        fits.priority = .defaultLow
        fits.isActive = true
        body.setContentCompressionResistancePriority(.required, for: .vertical)

        let footerRow = insetRow(footer)

        let divider = Divider()

        let content = NSStackView(views: [scroll, divider, footerRow])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 0
        content.translatesAutoresizingMaskIntoConstraints = false
        scroll.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        divider.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        footerRow.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        return content
    }

    static func insetRow(_ view: NSView) -> NSView {
        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(
                equalTo: row.leadingAnchor, constant: ChromeMetrics.Spacing.modalInsets.left),
            view.trailingAnchor.constraint(
                equalTo: row.trailingAnchor, constant: -ChromeMetrics.Spacing.modalInsets.right),
            view.topAnchor.constraint(equalTo: row.topAnchor, constant: footerInset),
            view.bottomAnchor.constraint(equalTo: row.bottomAnchor, constant: -footerInset),
        ])
        return row
    }

    static func footer(_ actions: ModalActionBar, failure: FormErrorLabel) -> NSStackView {
        let stack = NSStackView(views: [failure, actions])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = ChromeMetrics.Spacing.s10
        stack.setHuggingPriority(.defaultLow, for: .horizontal)
        for view in stack.arrangedSubviews { view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        return stack
    }

    static func revealTarget(for stop: NSView) -> NSView {
        var view: NSView? = stop
        while let current = view {
            if current is LabeledField { return current }
            view = current.superview
        }
        return stop
    }
}
