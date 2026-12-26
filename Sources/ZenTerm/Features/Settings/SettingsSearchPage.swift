import AppKit

enum SettingsSearchPage {
    static func build(
        results: [SettingsSearchResult], query: String,
        wire: (SettingsSearchResult, NavRow) -> Void
    ) -> NSStackView {
        let title = results.count == 1 ? "1 Result" : "\(results.count) Results"
        let header = FormCard.insetRow(ModalHeader(title: title))
        let body = results.isEmpty ? noMatch(query) : list(results, query: query, wire: wire)
        let clear = NSStackView(views: [KeycapView(shortcut: "esc"), SettingsDetail.emptyHint("Clear Search")])
        clear.orientation = .horizontal
        clear.alignment = .centerY
        clear.spacing = ChromeMetrics.Spacing.s4
        let footer = ModalActionBar(
            leading: results.isEmpty ? [] : [SettingsDetail.openHint()], trailing: [clear])
        return FormCard.verticalStack([header, body, Divider(), FormCard.insetRow(footer)], spacing: 0)
    }

    private static func list(
        _ results: [SettingsSearchResult], query: String,
        wire: (SettingsSearchResult, NavRow) -> Void
    ) -> NSView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = SettingsDetail.rowGap
        stack.translatesAutoresizingMaskIntoConstraints = false
        var lastPage: SettingsLanding?
        for result in results {
            let isList = [.workspaces, .machines, .tools].contains(result.page)
            if lastPage != result.page {
                if let last = stack.arrangedSubviews.last {
                    stack.setCustomSpacing(SettingsDetail.groupGap, after: last)
                }
                if !isList {
                    let caption = SectionCaption(result.pageTitle)
                    stack.addArrangedSubview(caption)
                    SettingsDetail.pinToListContent(caption, in: stack)
                    stack.setCustomSpacing(SettingsDetail.captionGap, after: caption)
                }
                lastPage = result.page
            }
            let row = NavRow(title: result.row.name, showsDisclosure: true, onActivate: {})
            let group = result.row.group
            if !isList && group != result.pageTitle && group != result.row.name {
                row.setDetail(group)
            }
            row.highlightTitle(query)
            wire(result, row)
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        return SettingsDetail.scroll(for: stack, outset: SettingsDetail.listOutset)
    }

    private static func noMatch(_ query: String) -> NSView {
        let empty = NSView()
        let message = SettingsDetail.emptyHint("No settings match “\(query)”.")
        message.translatesAutoresizingMaskIntoConstraints = false
        message.lineBreakMode = .byTruncatingMiddle
        message.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        empty.addSubview(message)
        NSLayoutConstraint.activate([
            message.centerXAnchor.constraint(equalTo: empty.centerXAnchor),
            message.centerYAnchor.constraint(equalTo: empty.centerYAnchor),
            message.leadingAnchor.constraint(
                greaterThanOrEqualTo: empty.leadingAnchor, constant: SettingsDetail.scrollInsets.left),
        ])
        return empty
    }
}
