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
    private static let parent = "id-air/t2"

    private func page(_ name: String, token: Int, parent: String?) -> Doc.Terminal {
        let record = PaneRecord(name: name, parent: 3, parentAddress: parent)
        return Doc.Terminal(
            cwd: "/", record: record, page: Doc.Page(url: "http://localhost:3000/\(name)", token: token))
    }

    private func workspace(beside terminal: String?, parent: String? = Self.parent) -> Doc.Workspace {
        var tab = Doc.Tab(
            key: UUID(), name: nil,
            panes: .split(
                axis: .vertical, ratio: 0.5, a: .leaf(Doc.Terminal(cwd: "/", terminal: terminal)),
                b: .leaf(page("tree", token: 40, parent: parent))),
            drawers: Doc.Drawers(
                bottom: page("bottom", token: 41, parent: parent), right: page("right", token: 42, parent: parent)),
            floats: [Doc.Float(pane: page("float", token: 43, parent: parent))])
        tab.scratch = page("scratch", token: 44, parent: parent)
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
        _ workspace: Doc.Workspace, liveElsewhere: [LiveTerminal] = [], endedForGood: Set<String> = [],
        endedParents: Set<String> = []
    ) -> LayoutRestore {
        LayoutRestore(
            document: Doc(workspaces: []),
            elsewhere: [LayoutRestore.MachineWorkspaces(machineID: "id-air", workspaces: [workspace])],
            live: [terminal("t1", pane: 8)], liveElsewhere: liveElsewhere, endedForGood: endedForGood,
            endedParents: endedParents, views: [], configs: [])
    }

    @Test(arguments: [nil, "air/t1", "desk/t1"])
    func aListingWithoutTheParentClosesNoPage_whateverElseItHolds(beside address: String?) {
        let air = workspace(beside: address)

        #expect(pages(restoreOfTheAir(air)) == Self.everywhere)
        #expect(pages(restoreOfTheAir(air, liveElsewhere: [terminal("air/t9", pane: 9)])) == Self.everywhere)
        #expect(pages(restoreOfTheAir(air, liveElsewhere: [terminal("desk/t1", pane: 9)])) == Self.everywhere)
        #expect(pages(restoreOfTheAir(air, endedForGood: ["air/t8"])) == Self.everywhere)
    }

    @Test(arguments: [nil, "air/t1", "desk/t1"])
    func aPageClosesOnceItsParentsServerSaysThatTerminalEnded(beside address: String?) {
        let air = workspace(beside: address)

        #expect(pages(restoreOfTheAir(air, endedParents: [Self.parent])).isEmpty)
        #expect(pages(restoreOfTheAir(air, endedParents: ["id-air/t3", "id-desk/t2"])) == Self.everywhere)
    }

    @Test func aPageSavedWithOnlyATokenStays_whenNoTerminalCarriesThatToken() {
        let older = workspace(beside: "air/t1", parent: nil)

        let restore = restoreOfTheAir(
            older, liveElsewhere: [terminal("air/t1", pane: 9)], endedForGood: ["air/t2"], endedParents: [Self.parent])

        #expect(pages(restore) == Self.everywhere)
        let restored = restore.windows.flatMap(\.workspaces).flatMap(\.layout.tabs).flatMap(\.terminals)
        #expect(restored.filter { $0.page != nil }.allSatisfy { $0.record?.parent == 3 }, "its agent lost the page")
    }

    @Test func anOlderAppsWriteOfAPageClosesNone() throws {
        let written = try Doc(workspaces: [workspace(beside: "t1")]).encoded()
        let older = String(decoding: written, as: UTF8.self)
            .replacingOccurrences(of: ##""parent":"id-air\/t2","##, with: "")
            .replacingOccurrences(of: ##""parent":"id-air/t2","##, with: "")
        #expect(!older.contains("id-air"), "the older app's write still names the parent: \(older)")

        let restore = LayoutRestore(
            document: try Doc.decode(Data(older.utf8)), live: [], endedParents: [Self.parent], views: [], configs: [])

        #expect(pages(restore) == Self.everywhere)
    }

    @Test func onlyThisMacsParentsNotListedRunningAreAskedAboutAtLaunch() {
        let listed = RelaunchTerminals(
            live: [terminal("t1", pane: 8)], elsewhere: [terminal("air/t2", pane: 9)], core: "id-mac")
        func asked(_ parent: String?, core: String? = "id-mac") -> Set<String> {
            LayoutRestore.pageParentsMissing(
                from: RelaunchTerminals(live: listed.live, elsewhere: listed.elsewhere, core: core),
                in: [workspace(beside: nil, parent: parent)])
        }

        #expect(asked("id-mac/t1").isEmpty)
        #expect(asked("id-mac/t2") == ["id-mac/t2"])
        #expect(asked("id-air/t2").isEmpty)
        #expect(asked("id-mac/t2", core: "id-new-store").isEmpty)
        #expect(asked(nil).isEmpty)
    }
}
