import Foundation
import LayoutKit
import ServerKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct LayoutRestorePageTests {
    private typealias Doc = LayoutDocument

    private static let everywhere: Set<String> = ["tree", "bottom", "right", "scratch", "float"]

    private func page(_ name: String, token: Int) -> Doc.Terminal {
        Doc.Terminal(
            cwd: "/", record: Doc.Record(name: name, parent: 3, outlivesParent: false),
            page: Doc.Page(url: "http://localhost:3000/\(name)", token: token))
    }

    private func workspace(beside terminal: String?) -> Doc.Workspace {
        var tab = Doc.Tab(
            key: UUID(), name: nil,
            panes: .split(
                axis: .vertical, ratio: 0.5, a: .leaf(Doc.Terminal(cwd: "/", terminal: terminal)),
                b: .leaf(page("tree", token: 40))),
            drawers: Doc.Drawers(bottom: page("bottom", token: 41), right: page("right", token: 42)),
            floats: [Doc.Float(pane: page("float", token: 43))])
        tab.scratch = page("scratch", token: 44)
        return Doc.Workspace(
            key: UUID(), folder: "/", configured: false, name: nil, pinnedName: nil, worktree: nil, tabs: [tab])
    }

    private func pages(_ restore: LayoutRestore) -> Set<String> {
        let tabs = restore.windows.flatMap(\.workspaces).flatMap(\.layout.tabs)
        return Set(tabs.flatMap(\.terminals).filter { $0.page != nil }.compactMap(\.record?.name))
    }

    private func terminal(_ address: String, pane: Int) -> LiveTerminal {
        LiveTerminal(address: address, cwd: "/", labels: [ServerLabel.pane: String(pane)])
    }

    private func restoreOfTheAir(
        beside address: String? = "air/t1", liveElsewhere: [LiveTerminal], endedForGood: Set<String> = []
    ) -> LayoutRestore {
        LayoutRestore(
            document: Doc(workspaces: []),
            elsewhere: [
                LayoutRestore.MachineWorkspaces(
                    machineID: "id-air", name: "air", workspaces: [workspace(beside: address)])
            ],
            live: [terminal("t1", pane: 8)], liveElsewhere: liveElsewhere, endedForGood: endedForGood, views: [],
            configs: [])
    }

    @Test func aListingWithoutAMachine_keepsEveryPageInItsWorkspaces() {
        #expect(pages(restoreOfTheAir(liveElsewhere: [])) == Self.everywhere)
        #expect(pages(restoreOfTheAir(liveElsewhere: [terminal("desk/t1", pane: 9)])) == Self.everywhere)
    }

    @Test func aListingWithAMachine_closesThePagesWhoseParentEndedThere_andKeepsThoseWhoseParentRuns() {
        #expect(pages(restoreOfTheAir(liveElsewhere: [terminal("air/t2", pane: 9)])).isEmpty)
        #expect(pages(restoreOfTheAir(liveElsewhere: [], endedForGood: ["air/t2"])).isEmpty)
        #expect(pages(restoreOfTheAir(liveElsewhere: [terminal("air/t2", pane: 3)])) == Self.everywhere)
    }

    @Test func aWorkspaceHoldingOnlyPages_isJudgedByItsOwnMachinesListing() {
        #expect(pages(restoreOfTheAir(beside: nil, liveElsewhere: [terminal("air/t2", pane: 9)])).isEmpty)
        #expect(
            pages(restoreOfTheAir(beside: nil, liveElsewhere: [terminal("desk/t1", pane: 9)])) == Self.everywhere)
    }

    @Test func aWorkspaceRunningATerminalOnAnUnlistedMachine_keepsItsPages() {
        let listed = [terminal("air/t2", pane: 9)]
        #expect(pages(restoreOfTheAir(beside: "desk/t1", liveElsewhere: listed)) == Self.everywhere)
    }

    @Test func aPageOnThisMacWhoseParentEndedCloses_whileAnotherMachineIsNotListed() {
        let restore = LayoutRestore(
            document: Doc(workspaces: [workspace(beside: "t1")]),
            elsewhere: [
                LayoutRestore.MachineWorkspaces(
                    machineID: "id-air", name: "air", workspaces: [workspace(beside: "air/t1")])
            ],
            live: [terminal("t1", pane: 8)], views: [], configs: [])

        let onThisMac = restore.windows.flatMap(\.workspaces).filter { $0.machineID == nil }
        #expect(onThisMac.flatMap(\.layout.tabs).flatMap(\.terminals).map(\.terminal) == ["t1"])
        #expect(pages(restore) == Self.everywhere)
    }

    @Test func aFailedListingOfThisMac_keepsItsPages_andAnEmptyOneClosesThem() {
        let saved = Doc(workspaces: [workspace(beside: "t1")])

        #expect(pages(LayoutRestore(document: saved, live: nil, views: [], configs: [])) == Self.everywhere)
        #expect(pages(LayoutRestore(document: saved, live: [], views: [], configs: [])).isEmpty)
    }
}
