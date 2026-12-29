import Foundation
import PageKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct PageAddressListRecentTests {
    private let machine = "recent-\(UUID())"

    private func url(_ address: String) throws -> URL { try #require(URL(string: address)) }

    private func recent(_ address: String, _ title: String, on machine: String? = nil) throws -> RecentPage {
        let url = try url(address)
        return try #require(RecentPage(url: url, title: title, machine: machine))
    }

    private func list(
        _ recent: [RecentPage], history: [PageHistoryEntry] = [], open: [PageAddressList.OpenPage] = [],
        on machine: String? = nil
    ) -> PageAddressList {
        PageAddressList(
            history: history, openPages: open, recent: recent, workspace: URL(fileURLWithPath: "/work"),
            machine: machine)
    }

    @Test func recentFollowsTheOtherSections_withoutThePagesTheyList() throws {
        let file = URL(fileURLWithPath: "/work/spec.md")
        let history = [
            PageHistoryEntry(offset: 0, url: try url("https://a.com/"), title: "A"),
            PageHistoryEntry(offset: -1, url: try url("http://127.0.0.1:6000/abc/spec.md"), title: "Spec", file: file),
        ]
        let open = [
            PageAddressList.OpenPage(
                token: 4, title: "B", url: try url("https://b.com/"), workspace: "", folder: nil)
        ]
        let pages = [
            try recent("https://c.com/", "C"), try recent("https://b.com/", "B"),
            try recent(file.absoluteString, "Spec"),
            try recent("https://a.com/", "A"), try recent("https://d.com/", "D"),
        ]

        let sections = list(pages, history: history, open: open).sections

        #expect(sections.map(\.caption) == ["This Pane", "Open Pages", "Recent"])
        #expect(sections.last?.suggestions.map(\.row.title) == ["C", "D"])
    }

    @Test func aTemporaryFilesPathStaysOnOneLine() throws {
        let file = URL(fileURLWithPath: "/tmp/two\nparts/spec.md")
        let served = try url("http://127.0.0.1:6000/abc/spec.md")
        let entry = PageHistoryEntry(offset: 0, url: served, title: "Spec", file: file)

        let row = try #require(list([], history: [entry]).sections.first?.suggestions.first?.row)

        #expect(row.subtitle == "/tmp/two parts/spec.md")
    }

    private func picks(of history: [PageHistoryEntry]) throws -> [PageAddressList.Pick?] {
        let list = list([], history: history)
        return try #require(list.sections.first).suggestions.map { list.pick(of: $0) }
    }

    private func fileEntry(_ offset: Int, _ suffix: String, title: String = "Sketch") throws -> PageHistoryEntry {
        PageHistoryEntry(
            offset: offset, url: try url("http://127.0.0.1:6000/abc/button.html\(suffix)"), title: title,
            file: URL(fileURLWithPath: "/work/button.html"))
    }

    @Test func aFilesHistoryEntries_areOneRow_thatPicksTheCurrentEntry() throws {
        let history = [
            try fileEntry(1, "#c=3"), try fileEntry(0, "?v=2#c=2"), try fileEntry(-1, "#c=1"), try fileEntry(-2, ""),
        ]

        #expect(try picks(of: history) == [.history(history[1].id)])
    }

    @Test func aFilesHistoryRow_picksTheNearestEntry_andKeepsItsPlace() throws {
        let current = PageHistoryEntry(offset: 0, url: try url("https://a.com/"), title: "A")
        let back = [current, try fileEntry(-1, "#c=2"), try fileEntry(-2, "#c=1")]
        let forward = [try fileEntry(2, "#c=2"), try fileEntry(1, "#c=1"), current, try fileEntry(-2, "")]
        let tied = [try fileEntry(1, "#c=2"), current, try fileEntry(-1, "#c=1")]

        #expect(try picks(of: back) == [.history(current.id), .history(back[1].id)])
        #expect(try picks(of: forward) == [.history(forward[1].id), .history(current.id)])
        #expect(try picks(of: tied) == [.history(tied[0].id), .history(current.id)])
    }

    @Test func historyEntriesOfDifferentAddressesOrTitles_keepTheirOwnRows() throws {
        let history = [
            PageHistoryEntry(offset: 0, url: try url("http://localhost:3000/#/users"), title: "App"),
            PageHistoryEntry(offset: -1, url: try url("http://localhost:3000/#/settings"), title: "App"),
            PageHistoryEntry(offset: -2, url: try url("http://127.0.0.1:3000/#/settings"), title: "App"),
            PageHistoryEntry(offset: -3, url: try url("https://example.com/docs"), title: "Docs"),
            PageHistoryEntry(offset: -4, url: try url("https://www.example.com/docs"), title: "Docs"),
            try fileEntry(-5, "#c=1", title: "Saved"),
            try fileEntry(-6, "#c=1"),
        ]

        #expect(try picks(of: history) == history.map { .history($0.id) })
    }

    @Test func aFilesHistoryRow_picksThePageAFailureCovers_overAForwardEntry() throws {
        let history = [try fileEntry(1, "#c=3"), try fileEntry(-1, "#c=2"), try fileEntry(-2, "#c=1")]

        #expect(try picks(of: history) == [.history(history[1].id)])
    }

    @Test func anotherMachinesPageNamesIt_andIsNotThePaneOfThisMacsSameAddress() throws {
        MachineNames.remember([Machine(id: machine, name: "air", state: .connected)])
        defer { MachineNames.remember([]) }
        let history = [PageHistoryEntry(offset: 0, url: try url("http://localhost:3000/"), title: "App")]
        let pages = [
            try recent("http://localhost:3000/", "App", on: machine),
            try recent("http://localhost:3000/", "App"),
        ]

        let rows = list(pages, history: history).sections.last?.suggestions

        #expect(rows?.map(\.returnHint?.label) == ["Open in New Tab on air"])
        #expect(rows?.map(\.trailingSymbol) == ["arrow.right"])
    }

    @Test func aRemovedMachineListsNoPages() throws {
        MachineNames.remember([Machine(id: machine, name: "air", state: .connected)])
        MachineNames.remember([])

        #expect(list([try recent("https://a.com/", "A", on: machine)]).sections.isEmpty)
    }

    @Test(arguments: [
        (Machine.State.unreachable, "Not Connected"), (.needsLogin, "Needs Login"), (.needsUpdate, "Needs Update"),
    ])
    func anOfflineMachinesPage_saysItsStateInTheFooter_inFaintInk(state: Machine.State, word: String) throws {
        MachineNames.remember([Machine(id: machine, name: "air", state: state)])
        defer { MachineNames.remember([]) }
        let pages = [
            try recent("http://localhost:3000/app", "App", on: machine),
            try recent("http://localhost:3000/", "", on: machine),
            try recent("https://b.com/", "B"),
        ]

        let rows = try #require(list(pages).sections.last).suggestions

        #expect(rows.map(\.returnHint?.label) == ["air · \(word)", "air · \(word)", "Open"])
        #expect(rows.map { $0.returnHint?.keys == nil } == [true, true, false])
        #expect(rows.map(\.row.ink) == [.faint, .faint, .normal])
    }

    @Test(arguments: [Machine.State.connected, .connecting])
    func aReachableMachinesPageReadsAsAnyOther(state: Machine.State) throws {
        MachineNames.remember([Machine(id: machine, name: "air", state: state)])
        defer { MachineNames.remember([]) }

        let row = list([try recent("http://localhost:3000/app", "App", on: machine)]).sections.last?.suggestions[0].row

        #expect(row?.subtitle == "localhost:3000/app")
        #expect(row?.ink == .normal)
    }

    private static let brain = "/opt/antigravity-cli/brain/b2ba5d85-2c37-4369-9092-d6ff3cbcb6b7/scratch"

    @Test func aFileRowInEverySection_leadsWithItsName_overItsPath() throws {
        let file = URL(fileURLWithPath: Self.brain + "/cutover-checklist.html")
        let history = [PageHistoryEntry(offset: 0, url: file, title: "cutover-checklist.html", file: file)]
        let open = [
            PageAddressList.OpenPage(token: 4, title: "", url: file, file: file, workspace: "", folder: nil)
        ]
        let spec = "file://\(Self.brain)/spec.md"

        let rows = list([try recent(spec, "spec.md")], history: history, open: open).sections
            .map { $0.suggestions[0].row }

        #expect(rows.map(\.title) == ["cutover-checklist.html", "cutover-checklist.html", "spec.md"])
        #expect(
            rows.map(\.subtitle)
                == ["cutover-checklist.html", "cutover-checklist.html", "spec.md"].map {
                    "\(Self.brain)/\($0)"
                })
    }

    @Test func aTitledFile_showsItsPathUnderTheTitle() throws {
        let rows = try #require(
            list([
                try recent("file://\(Self.brain)/eng-10904-postmortem.html", "Dialer Postmortem"),
                try recent("file:///work/specs/polish.md", "ZenTerm Polish Spec"),
                try recent("file:///work/polish.md", "Polish"),
            ]).sections.last
        ).suggestions.map(\.row)

        #expect(rows.map(\.title) == ["Dialer Postmortem", "ZenTerm Polish Spec", "Polish"])
        #expect(
            rows.map(\.subtitle) == ["\(Self.brain)/eng-10904-postmortem.html", "specs/polish.md", "polish.md"])
    }

    @Test func aPaneOnAnOfflineMachine_stillOpensItsPublicPages_butNotItsLocalhost() throws {
        MachineNames.remember([Machine(id: machine, name: "air", state: .unreachable)])
        defer { MachineNames.remember([]) }
        let pages = [
            try recent("https://b.com/", "B", on: machine), try recent("http://localhost:3000/", "App", on: machine),
        ]

        let rows = try #require(list(pages, on: machine).sections.last).suggestions

        #expect(rows.map(\.returnHint?.keys) == [PageAddressList.openHint.keys, nil])
        #expect(rows.map(\.row.ink) == [.normal, .faint])
    }

    @Test func aSiteKeepsItsPath_andAFileKeepsItsName_whenNarrow() throws {
        let pages = [try recent("https://b.com/docs?q=1", "B"), try recent("file:///work/specs/polish.md", "Polish")]

        let rows = try #require(list(pages).sections.last).suggestions

        #expect(rows.map(\.row.subtitleTruncation) == [.byTruncatingTail, .byTruncatingMiddle])
    }

    @Test func aPaneOnAnotherMachine_opensItsOwnPagesHere_andThisMacsInANewTab() throws {
        MachineNames.remember([Machine(id: machine, name: "air", state: .connected)])
        defer { MachineNames.remember([]) }
        let pages = [try recent("http://localhost:3000/", "App", on: machine), try recent("https://b.com/", "B")]

        let rows = list(pages, on: machine).sections.last?.suggestions

        #expect(rows?.map(\.returnHint?.label) == ["Open", "Open in New Tab on This Mac"])
        #expect(rows?.map(\.trailingSymbol) == [nil, "arrow.right"])
    }

    @Test(arguments: ["...", "…", "  ", ""])
    func aSitesPlaceholderTitle_givesWayToItsAddress(title: String) throws {
        let row = list([try recent("https://www.example.com/docs", title)]).sections.last?.suggestions[0].row

        #expect(row?.title == "example.com")
        #expect(row?.subtitle == "example.com/docs")
    }

    @Test func untitledPagesThatDifferInTheirFragment_stayApart() throws {
        let pages = ["#/settings/machines/air-in-the-office", "#/workspaces/zen-term/tabs-and-panes"]
        let rows = list(try pages.map { try recent("http://localhost:3000/\($0)", "") }).sections.last?.suggestions

        #expect(rows?.map(\.row.subtitle) == pages.map { "localhost:3000/\($0)" })
    }

    @Test func aWholeAddress_staysInTheSearch() throws {
        let query = "client_id=abc123&redirect=https%3A%2F%2Fapp.example.com%2Fcallback&state=zebra"
        let worktree = "file:///opt/worktrees/feature-zen-1366/docs/internal/notes.md"
        let sections = list([
            try recent("https://example.com/login?\(query)", "Sign In"),
            try recent("https://example.com/find?q=cat", "Cats"),
            try recent(worktree, "notes.md"),
        ]).sections
        var suggestions = FieldSuggestions(highlightsFirstMatch: false)
        suggestions.setSections(sections)

        for (typed, title) in [
            ("state=zebra", "Sign In"), ("feature-zen-1366", "notes.md"),
            ("/opt/worktrees/feature-zen-1366/docs/internal/notes.md", "notes.md"),
        ] {
            suggestions.query(typed)
            #expect(suggestions.matches.map(\.row.title) == [title])
        }
    }

    @Test func typingFiltersRecentWithTheOtherSections() throws {
        let history = [PageHistoryEntry(offset: 0, url: try url("https://a.com/docs"), title: "Guide")]
        let pages = [try recent("https://b.com/docs", "Manual"), try recent("https://c.com/", "Mail")]
        var suggestions = FieldSuggestions(highlightsFirstMatch: false)
        suggestions.setSections(list(pages, history: history).sections)

        suggestions.query("docs")
        #expect(suggestions.shown.map(\.caption) == ["This Pane", "Recent"])
        #expect(suggestions.matches.map(\.row.title) == ["Guide", "Manual"])

        suggestions.query("mail")
        #expect(suggestions.matches.map(\.row.title) == ["Mail"])
    }

    @Test func recentShowsItsNewestTwenty_andTypingReachesTheRest() throws {
        let pages = try (1...30).map { try recent("https://a.com/\($0)", "Page \($0)") }
        var suggestions = FieldSuggestions(highlightsFirstMatch: false)
        suggestions.setSections(list(pages).sections)

        suggestions.query("")
        #expect(suggestions.matches.map(\.row.title) == (1...20).map { "Page \($0)" })

        suggestions.query("page 30")
        #expect(suggestions.matches.map(\.row.title) == ["Page 30"])
    }

    @Test func aPickOnThePanesMachineLoadsThere_andAnotherMachinesOpensThroughIt() throws {
        MachineNames.remember([Machine(id: machine, name: "air", state: .connected)])
        defer { MachineNames.remember([]) }
        let here = try recent("http://localhost:3000/", "Here")
        let there = try recent("http://localhost:3000/", "There", on: machine)
        let rows = list([here, there])
        let picks = try #require(rows.sections.first).suggestions.compactMap(rows.pick(of:))
        #expect(picks == [.recent(here), .recent(there)])

        for (tunnel, loaded, opened) in [(nil, here, there), (machine, there, here)] {
            let page = PageSurface()
            defer { page.end() }
            page.tunnel = tunnel.map { PageForwards().tunnel(on: $0) }
            var elsewhere: [RecentPage] = []
            let take = { PageAddressList.take($0, in: page, focusing: { _ in }, opening: { elsewhere.append($0) }) }

            take(.recent(opened))
            #expect(elsewhere == [opened])
            #expect(page.url == nil, "the pane loaded another machine's page")

            take(.recent(loaded))
            #expect(elsewhere == [opened])
            #expect(page.url == loaded.address)
        }
    }
}
