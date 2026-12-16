import AppKit
import PageKit
import TerminalKit

// What a web pane's address list holds: the pane's own history, the pages open in other tabs and workspaces, then the
// pages any web pane has shown.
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

    static let currentMark = "Current"
    static let recentShown = 20
    // A row's suffix keeps its width while its title truncates, so this leaves the title room in a narrow list.
    static let suffixLimit = 40

    private struct Row {
        var content: PaneHeader.Content
        var isFile: Bool
        var mark: String?
        var offline: TerminalKit.Machine.State?
        var pick: Pick
    }

    private(set) var sections: [FieldSuggestions.Section] = []
    private var picks: [Pick] = []

    // `machine` is the one the pane loads through. A page on a machine this Mac no longer lists could not open.
    init(
        history: [PageHistoryEntry], openPages: [OpenPage], recent: [RecentPage], workspace: URL?, machine: String?
    ) {
        addSection("This Pane") {
            history.map { entry in
                let content = PaneCanvasController.pageHeaderContent(
                    title: entry.title, url: entry.url, file: entry.file, contentType: entry.contentType,
                    favicon: entry.favicon, workspace: workspace)
                return Row(
                    content: content, isFile: entry.file != nil, mark: entry.offset == 0 ? Self.currentMark : nil,
                    pick: .history(entry.id))
            }
        }
        addSection("Open Pages") {
            openPages.map { page in
                let content = PaneCanvasController.pageHeaderContent(
                    title: page.title, url: page.url, file: page.file, contentType: page.contentType,
                    favicon: page.favicon, workspace: page.folder)
                return Row(
                    content: content, isFile: page.file != nil, mark: page.workspace.isEmpty ? nil : page.workspace,
                    pick: .page(token: page.token))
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
                let site = PageFavicons.site(of: page.address, showing: page.file, on: page.machine)
                let content = PaneCanvasController.pageHeaderContent(
                    title: page.title, url: page.address, file: page.file, contentType: page.contentType,
                    favicon: site.flatMap(PaneCanvasController.chipFavicons.cached),
                    workspace: page.machine == machine ? workspace : nil)
                return Row(
                    content: content, isFile: page.file != nil, mark: machineName,
                    offline: page.machine.flatMap { MachineNames.offlineState($0) }, pick: .recent(page))
            }
        }
    }

    func pick(of suggestion: FieldSuggestions.Suggestion) -> Pick? {
        picks.indices.contains(suggestion.id) ? picks[suggestion.id] : nil
    }

    private mutating func addSection(_ caption: String, showing limit: Int = .max, rows: () -> [Row]) {
        let suggestions = rows().map { row in
            picks.append(row.pick)
            let name = Self.isPlaceholder(row.content.name) ? "" : row.content.name
            let address = row.content.address ?? HeaderAddress(full: "")
            return FieldSuggestions.Suggestion(
                id: picks.count - 1, text: [name, address.full].joined(separator: " "),
                row: Self.content(of: row, named: name, at: address), searchAliases: [address.shown])
        }
        guard !suggestions.isEmpty else { return }
        sections.append(FieldSuggestions.Section(caption: caption, suggestions: suggestions, shownLimit: limit))
    }

    private static func content(of row: Row, named name: String, at address: HeaderAddress) -> ListRow.Content {
        let state = row.offline?.word
        let separator = " · "
        let limit = suffixLimit - (state.map { $0.count + separator.count } ?? 0)
        let title: String
        let place: String
        switch (row.isFile, name.isEmpty) {
        case (true, true): (title, place) = (address.name, address.shortFolder(within: limit))
        case (true, false): (title, place) = (name, address.shortFile(within: limit))
        case (false, true): (title, place) = (address.shown, "")
        case (false, false): (title, place) = (name, address.shortSite(within: limit))
        }
        let suffix = [state, place.isEmpty ? nil : place].compactMap { $0 }.joined(separator: separator)
        return ListRow.Content(
            title: title, note: row.mark, titleSuffix: suffix.isEmpty ? nil : suffix,
            leading: .process(row.content.process), ink: row.offline == nil ? .normal : .faint)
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
