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

    @Test func anotherMachinesPageNamesIt_andIsNotThePaneOfThisMacsSameAddress() throws {
        MachineNames.remember([Machine(id: machine, name: "air", state: .connected)])
        defer { MachineNames.remember([]) }
        let history = [PageHistoryEntry(offset: 0, url: try url("http://localhost:3000/"), title: "App")]
        let pages = [
            try recent("http://localhost:3000/", "App", on: machine),
            try recent("http://localhost:3000/", "App"),
        ]

        let rows = list(pages, history: history).sections.last?.suggestions

        #expect(rows?.map(\.row.note) == ["air"])
    }

    @Test func aRemovedMachineListsNoPages() throws {
        MachineNames.remember([Machine(id: machine, name: "air", state: .connected)])
        MachineNames.remember([])

        #expect(list([try recent("https://a.com/", "A", on: machine)]).sections.isEmpty)
    }

    @Test(arguments: [
        (Machine.State.unreachable, "Not Connected"), (.needsLogin, "Needs Login"), (.needsUpdate, "Needs Update"),
    ])
    func anOfflineMachinesPage_saysItsState_inFaintInk(state: Machine.State, word: String) throws {
        MachineNames.remember([Machine(id: machine, name: "air", state: state)])
        defer { MachineNames.remember([]) }
        let pages = [
            try recent("http://localhost:3000/app", "App", on: machine),
            try recent("http://localhost:3000/", "", on: machine),
            try recent("https://b.com/", "B"),
        ]

        let rows = try #require(list(pages).sections.last).suggestions.map(\.row)

        #expect(rows.map(\.titleSuffix) == ["\(word) · localhost:3000/app", word, "b.com"])
        #expect(rows.map(\.note) == ["air", "air", nil])
        #expect(rows.map(\.ink) == [.faint, .faint, .normal])
    }

    @Test(arguments: [Machine.State.connected, .connecting])
    func aReachableMachinesPageReadsAsAnyOther(state: Machine.State) throws {
        MachineNames.remember([Machine(id: machine, name: "air", state: state)])
        defer { MachineNames.remember([]) }

        let row = list([try recent("http://localhost:3000/app", "App", on: machine)]).sections.last?.suggestions[0].row

        #expect(row?.titleSuffix == "localhost:3000/app")
        #expect(row?.ink == .normal)
    }

    private static let brain = "/opt/antigravity-cli/brain/b2ba5d85-2c37-4369-9092-d6ff3cbcb6b7/scratch"

    @Test func aFileRowInEverySection_leadsWithItsName_besideItsShortFolder() throws {
        let file = URL(fileURLWithPath: Self.brain + "/cutover-checklist.html")
        let history = [PageHistoryEntry(offset: 0, url: file, title: "cutover-checklist.html", file: file)]
        let open = [
            PageAddressList.OpenPage(token: 4, title: "", url: file, file: file, workspace: "", folder: nil)
        ]
        let spec = "file://\(Self.brain)/spec.md"

        let rows = list([try recent(spec, "spec.md")], history: history, open: open).sections
            .map { $0.suggestions[0].row }

        #expect(rows.map(\.title) == ["cutover-checklist.html", "cutover-checklist.html", "spec.md"])
        #expect(rows.map(\.titleSuffix) == Array(repeating: "/opt/…/scratch", count: 3))
    }

    @Test func aTitledFile_showsItsNameWholeBesideTheTitle() throws {
        let rows = try #require(
            list([
                try recent("file://\(Self.brain)/eng-10904-postmortem.html", "Dialer Postmortem"),
                try recent("file:///work/specs/polish.md", "ZenTerm Polish Spec"),
                try recent("file:///work/polish.md", "Polish"),
            ]).sections.last
        ).suggestions.map(\.row)

        #expect(rows.map(\.title) == ["Dialer Postmortem", "ZenTerm Polish Spec", "Polish"])
        #expect(
            rows.map(\.titleSuffix) == ["/opt/…/scratch/eng-10904-postmortem.html", "specs/polish.md", "polish.md"])
    }

    @Test(arguments: ["...", "…", "  ", ""])
    func aSitesPlaceholderTitle_givesWayToItsAddress(title: String) throws {
        let row = list([try recent("https://www.example.com/docs", title)]).sections.last?.suggestions[0].row

        #expect(row?.title == "example.com/docs")
        #expect(row?.titleSuffix == nil)
    }

    @Test func untitledPagesThatDifferInTheirFragment_stayApart() throws {
        let pages = ["#/settings/machines/air-in-the-office", "#/workspaces/zen-term/tabs-and-panes"]
        let rows = list(try pages.map { try recent("http://localhost:3000/\($0)", "") }).sections.last?.suggestions

        #expect(rows?.map(\.row.title) == pages.map { "localhost:3000/\($0)" })
    }

    @Test func anOfflinePagesSuffix_fitsTheLimitWithItsState() throws {
        MachineNames.remember([Machine(id: machine, name: "air", state: .unreachable)])
        defer { MachineNames.remember([]) }
        let file = "file://\(Self.brain)/outside-readers-instructions-for-the-review.html"

        let rows = list([
            try recent(file, "Guide", on: machine),
            try recent("https://docs.example.com/getting-started-with-the-api", "Start", on: machine),
        ]).sections.last?.suggestions

        #expect(rows?.compactMap(\.row.titleSuffix).filter { $0.count <= PageAddressList.suffixLimit }.count == 2)
    }

    @Test func aLongQueryLeavesTheRow_andStaysInTheSearch() throws {
        let query = "client_id=abc123&redirect=https%3A%2F%2Fapp.example.com%2Fcallback&state=zebra"
        let worktree = "file:///opt/worktrees/feature-zen-1366/docs/internal/notes.md"
        let sections = list([
            try recent("https://example.com/login?\(query)", "Sign In"),
            try recent("https://example.com/find?q=cat", "Cats"),
            try recent(worktree, "notes.md"),
        ]).sections
        #expect(
            sections.last?.suggestions.map(\.row.titleSuffix) == [
                "example.com/login", "example.com/find?q=cat", "/opt/…/feature-zen-1366/docs/internal",
            ])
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
