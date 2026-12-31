import AppKit
import ControlProtocol
import PageKit
import TerminalKit
import ZenTermCore

// What a page's address list holds: the pane's own history, the pages open in other tabs and workspaces, then the
// pages shown before in any pane.
struct PageAddressList: Equatable {
    enum Pick: Equatable {
        case history(UUID)
        case page(token: Int)
        case recent(RecentPage)
    }

    struct OpenPage: Equatable {
        var token: Int
        var title: String
        var url: URL?
        var file: URL?
        var contentType: String?
        var favicon: NSImage?
        var workspace: String
        var folder: URL?
        var machine: String?
    }

    static let recentShown = 20
    static let openHint = HintFooter.Hint(keys: RowMenu.returnKey, label: "Open")

    private struct Row {
        var content: PaneHeader.Content
        var isFile: Bool
        var isOffline = false
        var leavesPane = false
        var hint = PageAddressList.openHint
        var pick: Pick
    }

    private struct PageKey: Hashable {
        var name: String
        var address: String?
    }

    private(set) var sections: [FieldSuggestions.Section] = []
    private var picks: [Pick] = []

    // `machine` is the one the pane loads through. A page on a machine this Mac no longer lists could not open.
    init(
        history: [PageHistoryEntry], openPages: [OpenPage], recent: [RecentPage], workspace: URL?, machine: String?
    ) {
        addSection("This Pane") {
            let rows = history.map { entry in
                let content = PaneCanvasController.pageHeaderContent(
                    title: entry.title, url: entry.url, file: entry.file, contentType: entry.contentType,
                    favicon: entry.favicon, workspace: workspace)
                return Row(content: content, isFile: entry.file != nil, pick: .history(entry.id))
            }
            return Self.nearestOfEachPage(rows, to: history.firstIndex { $0.offset <= 0 } ?? 0)
        }
        addSection("Open Pages") {
            openPages.map { page in
                let content = PaneCanvasController.pageHeaderContent(
                    title: page.title, url: page.url, file: page.file, contentType: page.contentType,
                    favicon: page.favicon, workspace: page.folder)
                return Row(
                    content: content, isFile: page.file != nil, leavesPane: true,
                    hint: Self.switchHint(to: page.workspace), pick: .page(token: page.token))
            }
        }
        let listed = Set(
            history.map { RecentPage.id(of: $0.file ?? $0.url, on: machine) }
                + openPages.compactMap { page in
                    (page.file ?? page.url).map { RecentPage.id(of: $0, on: page.machine) }
                })
        addSection("Recent", showing: Self.recentShown) {
            recent.compactMap { page in
                let machineName = page.machine.flatMap { MachineNames.listed($0) }
                guard !listed.contains(page.id), page.machine == nil || machineName != nil else { return nil }
                let leavesPane = page.machine != machine
                let needsMachine = leavesPane || page.file != nil || page.address.isLoopback
                let offline = needsMachine ? page.machine.flatMap { MachineNames.offlineState($0) } : nil
                let site = PageFavicons.site(of: page.address, showing: page.file, on: page.machine)
                let content = PaneCanvasController.pageHeaderContent(
                    title: page.title, url: page.address, file: page.file, contentType: page.contentType,
                    favicon: site.flatMap(PaneCanvasController.chipFavicons.cached),
                    workspace: page.machine == machine ? workspace : nil)
                return Row(
                    content: content, isFile: page.file != nil, isOffline: offline != nil, leavesPane: leavesPane,
                    hint: Self.recentHint(on: machineName, offline: offline, leavesPane: leavesPane),
                    pick: .recent(page))
            }
        }
    }

    func pick(of suggestion: FieldSuggestions.Suggestion) -> Pick? {
        picks.indices.contains(suggestion.id) ? picks[suggestion.id] : nil
    }

    private mutating func addSection(_ caption: String, showing limit: Int = .max, rows: () -> [Row]) {
        let suggestions = rows().map { row in
            picks.append(row.pick)
            let name = Self.name(of: row)
            let address = row.content.address ?? AddressLabel()
            return FieldSuggestions.Suggestion(
                id: picks.count - 1, text: [name, address.full].joined(separator: " "),
                row: Self.content(of: row, named: name, at: address), searchAliases: [address.shown()],
                trailingSymbol: row.leavesPane ? "arrow.right" : nil, returnHint: row.hint)
        }
        guard !suggestions.isEmpty else { return }
        sections.append(FieldSuggestions.Section(caption: caption, suggestions: suggestions, shownLimit: limit))
    }

    // `rows` are newest first, so the forward one of two as near `current` is kept.
    private static func nearestOfEachPage(_ rows: [Row], to current: Int) -> [Row] {
        let pages = Dictionary(grouping: rows.indices) { index in
            PageKey(name: name(of: rows[index]), address: rows[index].content.address?.full)
        }
        let nearest = pages.values.compactMap { $0.min { abs($0 - current) < abs($1 - current) } }
        return nearest.sorted().map { rows[$0] }
    }

    private static func name(of row: Row) -> String {
        isPlaceholder(row.content.name) ? "" : row.content.name
    }

    private static func content(of row: Row, named name: String, at address: AddressLabel) -> ListRow.Content {
        let title = name.isEmpty ? address.name : name
        let place = address.badge == .temporary ? DisplayName.singleLine(address.full) : address.shown()
        return ListRow.Content(
            title: title, subtitle: place == title ? nil : place,
            subtitleTruncation: row.isFile ? .byTruncatingMiddle : .byTruncatingTail,
            leading: .process(row.content.process), ink: row.isOffline ? .faint : .normal, leadingOnTitleLine: true)
    }

    private static func switchHint(to workspace: String) -> HintFooter.Hint {
        HintFooter.Hint(
            keys: RowMenu.returnKey, label: workspace.isEmpty ? "Switch to Tab" : "Switch to Tab in \(workspace)"
        )
    }

    private static func recentHint(
        on machine: String?, offline: TerminalKit.Machine.State?, leavesPane: Bool
    ) -> HintFooter.Hint {
        if let machine, let offline { return HintFooter.Hint(label: "\(machine) · \(offline.word)") }
        guard leavesPane else { return openHint }
        return HintFooter.Hint(
            keys: RowMenu.returnKey, label: "Open in New Tab on \(machine ?? "This Mac")")
    }

    // What some sites title a page until it loads: "..." or nothing but spaces.
    private static func isPlaceholder(_ title: String) -> Bool {
        title.allSatisfy { $0.isWhitespace || $0 == "." || $0 == "…" }
    }

    // A page's sign-ins and forwards belong to one machine, so another machine's page opens in a pane of its own.
    @MainActor
    static func take(
        _ pick: Pick, in page: PageSurface, focusing focus: (Int) -> Void, opening open: (RecentPage) -> Void
    ) {
        switch pick {
        case .history(let id): page.goToHistoryEntry(id)
        case .page(let token): focus(token)
        case .recent(let recent) where recent.machine == page.tunnel?.machine: page.load(recent.address)
        case .recent(let recent): open(recent)
        }
    }
}

extension PaneHeader {
    func listAddresses(
        of page: PageSurface, workspace: URL?, openPages: @escaping () -> [PageAddressList.OpenPage],
        recent: PageHistory, focus: @escaping (Int) -> Void, open: @escaping (RecentPage) -> Void
    ) {
        addressList = { [weak page] in
            recent.checkFiles()
            return PageAddressList(
                history: page?.history ?? [], openPages: openPages(), recent: recent.listed, workspace: workspace,
                machine: page?.tunnel?.machine)
        }
        onAddressPick = { [weak page] pick in
            guard let page else { return }
            PageAddressList.take(pick, in: page, focusing: focus, opening: open)
        }
    }
}
