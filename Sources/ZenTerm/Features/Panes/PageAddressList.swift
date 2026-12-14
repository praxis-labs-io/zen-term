import AppKit
import PageKit

// What a web pane's address list holds: the pane's own history, then the pages open in other tabs and workspaces.
struct PageAddressList: Equatable {
    enum Pick: Equatable {
        case history(UUID)
        case page(token: Int)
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
    }

    static let currentMark = "Current"

    private(set) var sections: [FieldSuggestions.Section] = []
    private var picks: [Pick] = []

    init(history: [PageHistoryEntry], openPages: [OpenPage], workspace: URL?) {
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
    }

    func pick(of suggestion: FieldSuggestions.Suggestion) -> Pick? {
        picks.indices.contains(suggestion.id) ? picks[suggestion.id] : nil
    }

    private mutating func addSection(_ caption: String, rows: () -> [(PaneHeader.Content, String?, Pick)]) {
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
        sections.append(FieldSuggestions.Section(caption: caption, suggestions: suggestions))
    }

    @MainActor
    static func take(_ pick: Pick, in page: PageSurface, focusing focus: (Int) -> Void) {
        switch pick {
        case .history(let id): page.goToHistoryEntry(id)
        case .page(let token): focus(token)
        }
    }
}

extension PaneHeader {
    func listAddresses(
        of page: PageSurface, workspace: URL?, openPages: @escaping () -> [PageAddressList.OpenPage],
        focus: @escaping (Int) -> Void
    ) {
        addressList = { [weak page] in
            PageAddressList(history: page?.history ?? [], openPages: openPages(), workspace: workspace)
        }
        onAddressPick = { [weak page] pick in
            guard let page else { return }
            PageAddressList.take(pick, in: page, focusing: focus)
        }
    }
}
