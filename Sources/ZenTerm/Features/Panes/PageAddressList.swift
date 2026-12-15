import AppKit
import PageKit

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
                return (content, entry.offset == 0 ? Self.currentMark : nil, .history(entry.id))
            }
        }
        addSection("Open Pages") {
            openPages.map { page in
                let content = PaneCanvasController.pageHeaderContent(
                    title: page.title, url: page.url, file: page.file, contentType: page.contentType,
                    favicon: page.favicon, workspace: page.folder)
                return (content, page.workspace.isEmpty ? nil : page.workspace, .page(token: page.token))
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
                return (content, machineName, .recent(page))
            }
        }
    }

    func pick(of suggestion: FieldSuggestions.Suggestion) -> Pick? {
        picks.indices.contains(suggestion.id) ? picks[suggestion.id] : nil
    }

    private mutating func addSection(
        _ caption: String, showing limit: Int = .max, rows: () -> [(PaneHeader.Content, String?, Pick)]
    ) {
        let suggestions = rows().map { content, mark, pick in
            picks.append(pick)
            let address = content.address?.shown ?? ""
            let title = content.name.isEmpty ? address : content.name
            return FieldSuggestions.Suggestion(
                id: picks.count - 1, text: [content.name, content.address?.full ?? ""].joined(separator: " "),
                row: ListRow.Content(
                    title: title, note: mark, titleSuffix: content.name.isEmpty ? nil : address,
                    leading: .process(content.process)),
                searchAliases: [address])
        }
        guard !suggestions.isEmpty else { return }
        sections.append(FieldSuggestions.Section(caption: caption, suggestions: suggestions, shownLimit: limit))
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
            PageAddressList(
                history: page?.history ?? [], openPages: openPages(), recent: recent.pages, workspace: workspace,
                machine: page?.tunnel?.machine)
        }
        onAddressPick = { [weak page] pick in
            guard let page else { return }
            PageAddressList.take(pick, in: page, focusing: focus, opening: open)
        }
    }
}
