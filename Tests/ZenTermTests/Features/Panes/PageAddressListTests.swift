import AppKit
import PageKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct PageAddressListTests {
    private let workspace = URL(fileURLWithPath: "/Users/me/Dev/app")

    private func entry(_ offset: Int, _ address: String, _ title: String, file: String? = nil) -> PageHistoryEntry {
        PageHistoryEntry(
            offset: offset, url: URL(string: address)!, title: title, file: file.map { URL(fileURLWithPath: $0) })
    }

    private var history: [PageHistoryEntry] {
        [
            entry(1, "http://127.0.0.1:3000/settings", "Settings"),
            entry(0, "https://www.example.com/docs/start", "Getting Started"),
            entry(-1, "https://example.com/", "example.com"),
            entry(
                -2, "http://127.0.0.1:60954/abc/web-pane.md", "web-pane.md",
                file: "/Users/me/Dev/app/specs/web-pane.md"),
        ]
    }

    private var openPages: [PageAddressList.OpenPage] {
        [
            PageAddressList.OpenPage(
                token: 41, title: "Projects", url: URL(string: "http://localhost:3001/projects"), file: nil,
                workspace: "Craftwork", folder: URL(fileURLWithPath: "/Users/me/Dev/craftwork"))
        ]
    }

    private func list() -> PageAddressList {
        PageAddressList(history: history, openPages: openPages, workspace: workspace)
    }

    @Test func thisPaneListsItsHistoryInTheOrderGiven_withTheCurrentPageMarked() {
        let pane = list().sections[0]

        #expect(pane.caption == "This Pane")
        #expect(
            pane.suggestions.map(\.row.title) == ["Settings", "Getting Started", "example.com", "specs/web-pane.md"])
        #expect(pane.suggestions.map(\.row.note) == [nil, "Current", nil, nil])
    }

    @Test func aRowShowsTheTitle_theShortAddress_andThePagesChip() {
        let rows = list().sections[0].suggestions.map(\.row)

        #expect(rows[0].titleSuffix == "localhost:3000/settings")
        #expect(rows[1].titleSuffix == "example.com/docs/start")
        #expect(rows[1].leading == .process(.web))
        #expect(rows[2].titleSuffix == nil, "a title that is only the host gives way to the address")
        #expect(rows[3].titleSuffix == nil, "a file whose title is its name shows its short path once")
    }

    @Test func openPagesListsThePagesElsewhere_withTheirWorkspace() {
        let open = list().sections[1]

        #expect(open.caption == "Open Pages")
        #expect(open.suggestions.map(\.row.title) == ["Projects"])
        #expect(open.suggestions[0].row.titleSuffix == "localhost:3001/projects")
        #expect(open.suggestions[0].row.note == "Craftwork")
    }

    @Test func historyAndOpenPagesUseThePageChips() {
        let url = URL(string: "https://example.com/")!
        let file = URL(fileURLWithPath: "/work/chart")
        let icon = NSImage(size: NSSize(width: 1, height: 1))
        let history = [
            PageHistoryEntry(offset: 0, url: url, title: "Site", favicon: icon),
            PageHistoryEntry(offset: -1, url: file, title: "Chart", file: file, contentType: "image/png"),
        ]
        let openPages = [
            PageAddressList.OpenPage(
                token: 1, title: "Site", url: url, file: nil, favicon: icon, workspace: "", folder: nil),
            PageAddressList.OpenPage(
                token: 2, title: "Chart", url: file, file: file, contentType: "image/png", workspace: "", folder: nil),
        ]
        let list = PageAddressList(history: history, openPages: openPages, workspace: nil)
        let siteChip = ProcessIcon.forPage(file: nil, contentType: nil, favicon: icon)
        let fileChip = ProcessIcon.forPage(file: file, contentType: "image/png")

        #expect(
            list.sections.map { $0.suggestions.map(\.row.leading) } == [
                [.process(siteChip), .process(fileChip)],
                [.process(siteChip), .process(fileChip)],
            ])
    }

    @Test func aSectionWithNoRows_isLeftOut() {
        let noneOpen = PageAddressList(history: history, openPages: [], workspace: workspace)
        let blank = PageAddressList(history: [], openPages: openPages, workspace: workspace)

        #expect(noneOpen.sections.map(\.caption) == ["This Pane"])
        #expect(blank.sections.map(\.caption) == ["Open Pages"])
    }

    @Test func typing_filtersOnTheTitleAndTheFullAddress() {
        var suggestions = FieldSuggestions(highlightsFirstMatch: false)
        suggestions.setSections(list().sections)

        suggestions.query("3001")
        #expect(suggestions.matches.map(\.row.title) == ["Projects"])

        suggestions.query("localhost:3000/settings")
        #expect(suggestions.matches.map(\.row.title) == ["Settings"])

        suggestions.query("getting started")
        #expect(suggestions.matches.map(\.row.title) == ["Getting Started"])

        suggestions.query("example")
        #expect(Set(suggestions.matches.map(\.row.title)) == ["Getting Started", "example.com"])

        suggestions.query("zzzz")
        #expect(!suggestions.isOpen, "typed text that matches no row leaves Return to load it")
    }

    @Test func aRowsPick_isItsHistoryEntryOrItsPane() {
        let history = history
        let list = PageAddressList(history: history, openPages: openPages, workspace: workspace)
        let rows = list.sections.flatMap(\.suggestions)

        #expect(rows.map(list.pick(of:)) == history.map { .history($0.id) } + [.page(token: 41)])
    }

    @Test func pickingAnOpenPage_focusesItsPane_andLoadsNothing() {
        let page = PageSurface()
        defer { page.end() }
        var focused: [Int] = []

        PageAddressList.take(.page(token: 41), in: page, focusing: { focused.append($0) })

        #expect(focused == [41])
        #expect(!page.hasWebView, "the pick loaded a page")
    }

    @Test func pickingAHistoryRow_movesToTheSameEntry_afterHistoryChanges() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "address-list-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let page = PageSurface()
        defer { page.end() }
        for name in ["One", "Two", "Three", "Four"] {
            let file = folder.appending(path: "\(name).html")
            try Data("<title>\(name)</title>".utf8).write(to: file)
        }
        for name in ["One", "Two", "Three"] {
            let file = folder.appending(path: "\(name).html")
            page.load(file)
            #expect(await page.settled(within: 5).error == nil)
        }
        let list = PageAddressList(history: page.history, openPages: [], workspace: folder)
        let row = try #require(list.sections.first?.suggestions.last)
        let pick = try #require(list.pick(of: row))
        var focused: [Int] = []

        page.load(folder.appending(path: "Four.html"))
        #expect(await page.settled(within: 5).error == nil)
        PageAddressList.take(pick, in: page, focusing: { focused.append($0) })
        let load = await page.settled(within: 5)

        #expect(load.title == "One")
        #expect(page.history.map(\.offset) == [3, 2, 1, 0], "the pick moved through history, with no fresh load")
        #expect(focused.isEmpty)
    }
}
