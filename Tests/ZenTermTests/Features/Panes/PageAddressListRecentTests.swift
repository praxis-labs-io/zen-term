import Foundation
import PageKit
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
        MachineNames.remember("air", for: machine)
        let history = [PageHistoryEntry(offset: 0, url: try url("http://localhost:3000/"), title: "App")]
        let pages = [
            try recent("http://localhost:3000/", "App", on: machine),
            try recent("http://localhost:3000/", "App"),
        ]

        let rows = list(pages, history: history).sections.last?.suggestions

        #expect(rows?.map(\.row.note) == ["air"])
    }

    @Test func aMachineThisMacNoLongerKnowsListsNoPages() throws {
        #expect(list([try recent("https://a.com/", "A", on: machine)]).sections.isEmpty)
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

    @Test func aPickOnThePanesMachineLoadsThere_andAnotherMachinesOpensThroughIt() throws {
        MachineNames.remember("air", for: machine)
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
