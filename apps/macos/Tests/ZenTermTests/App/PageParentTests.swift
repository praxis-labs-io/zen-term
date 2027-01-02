import ControlProtocol
import Foundation
import LayoutKit
import PaneKit
import ServerKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct PageParentTests {
    private typealias Doc = LayoutDocument

    private static let agent = "server:id-air/t7"
    private static let parent = "id-air/t7"

    private func handle(_ token: Int, _ record: PaneRecord) -> PaneHandle {
        PaneHandle(token: token, content: .terminal(RecordingSurface()), location: .tree, record: record)
    }

    private func relaunched(
        listing: [LiveTerminal], endedParents: Set<String> = []
    ) -> [Doc.Terminal] {
        let page = Doc.Terminal(
            cwd: "/", record: PaneRecord(name: "spec", parent: 3, parentAddress: Self.parent),
            page: Doc.Page(url: "http://localhost:3000", token: 40, agentID: Self.agent))
        let tab = Doc.Tab(
            key: UUID(), name: nil,
            panes: .split(
                axis: .vertical, ratio: 0.5, a: .leaf(Doc.Terminal(cwd: "/", terminal: "air/t7")), b: .leaf(page)),
            drawers: Doc.Drawers(), floats: [])
        let workspace = Doc.Workspace(
            key: UUID(), folder: "/", configured: false, name: nil, pinnedName: nil, worktree: nil, tabs: [tab])
        let restore = LayoutRestore(
            document: Doc(workspaces: []),
            elsewhere: [LayoutRestore.MachineWorkspaces(machineID: "id-air", workspaces: [workspace])], live: [],
            liveElsewhere: listing, endedParents: endedParents, views: [], configs: [])
        return restore.windows.flatMap(\.workspaces).flatMap(\.layout.tabs).flatMap(\.terminals)
    }

    @Test func aPageKeptThroughALaunchThatHadNotListedItsMachine_followsItsParentsNewToken_andClosesWithIt() throws {
        let restored = relaunched(listing: [])
        let pane = try #require(restored.first { $0.page == nil })
        let stored = try #require(restored.first { $0.page != nil })
        let token = try #require(PaneReattachments().reattaching(pane).pane)
        #expect(token != 3, "the parent's pane kept its token, so this launch tests nothing")
        #expect(stored.pageRecord().parent == nil, "a page names a pane before that pane shows its parent")

        let page = handle(40, stored.pageRecord().followingParent { $0 == Self.parent ? token : nil })

        #expect(page.record.parent == token)
        let scope = try #require(
            PageCallerScope(
                caller: ControlCaller(pane: token, cwd: nil), agentAtOrAbove: { _ in Self.agent },
                parentOf: { _ in nil }))
        for command in [ControlCommand.pageRead, .pageNavigate, .paneClose] {
            let refusal = scope.refusal(
                of: command, owner: .init(agentID: stored.page?.agentID, opener: page.record.parent))
            #expect(refusal == nil, "the agent lost its page: \(command)")
        }
        #expect(WindowControlCoordinator.closingPages(ofEnded: [Self.parent], pages: [page]) == [40])
        let saved = Doc.Terminal(cwd: "/", record: page.record, page: Doc.Page(url: "", token: 40))
        #expect(saved.page?.parent == Self.parent, "the next launch lost the parent")
    }

    @Test func aPageOutlivesALaunchWhileItsParentRuns_andNotOneAfterItsParentEnded() {
        let listed = [LiveTerminal(address: "air/t7", cwd: "/", labels: [ServerLabel.pane: "3"])]
        #expect(relaunched(listing: listed).compactMap(\.page?.parent) == [Self.parent])
        let ended = relaunched(listing: listed, endedParents: [Self.parent])
        #expect(ended.map(\.terminal) == ["air/t7"], "the page stayed, or the ending closed the pane too")
    }

    @Test func aFreshTerminalInTheParentsPaneClosesThePage_andLeavesThePane() {
        let pane = handle(12, PaneRecord(name: "agent"))
        let page = handle(40, PaneRecord(parentAddress: Self.parent).followingParent { _ in nil })

        #expect(WindowControlCoordinator.closingPages(ofEnded: [Self.parent], pages: [pane, page]) == [40])
        #expect(page.record.parent == nil, "the page took the pane's new terminal for its parent")
    }

    @Test func aReleasedTokenClosesOnlyAPageOpenedHereByAPaneWithNoServerTerminal() {
        let opened = handle(40, PaneRecord(parent: 12))
        let addressed = handle(41, PaneRecord(parent: 12, parentAddress: Self.parent))
        let stored = Doc.Terminal(cwd: "/", record: PaneRecord(parent: 12), page: Doc.Page(url: "", token: 42))
        let tokenOnly = handle(42, stored.pageRecord())
        let outliving = handle(43, PaneRecord(parent: 12, outlivesParent: true))

        let closing = WindowControlCoordinator.closingChildTokens(
            of: [12], isLive: { _ in false }, panes: [opened, addressed, tokenOnly, outliving])

        #expect(closing == [40])
        #expect(tokenOnly.record.parent == 12, "the agent that opened a token-only page lost it")
        #expect(!tokenOnly.closes(with: [12]), "a close warning counts a page that stays")
        #expect(addressed.closes(with: [12]), "a close warning leaves out a page that closes")
    }

    @Test func onlyTheEndedParentsPagesClose_andNoneThatOutlivesIt() {
        let pages = [
            handle(40, PaneRecord(parentAddress: Self.parent)),
            handle(41, PaneRecord(parentAddress: "id-desk/t7")),
            handle(42, PaneRecord(parentAddress: Self.parent, outlivesParent: true)),
            handle(43, PaneRecord(parent: 12)),
        ]

        #expect(WindowControlCoordinator.closingPages(ofEnded: [Self.parent], pages: pages) == [40])
        #expect(WindowControlCoordinator.closingPages(ofEnded: [], pages: pages).isEmpty)
    }

    @Test func aNavigationAnOlderAppWroteKeepsTheParent_andANewOpenersReplacesIt() {
        let shown = PaneRecord(name: "spec", parentAddress: Self.parent)
        func stored(_ record: PaneRecord) -> PaneRecord {
            Doc.Terminal(cwd: "/", record: record, page: Doc.Page(url: "", token: 40)).pageRecord(replacing: shown)
        }

        #expect(stored(PaneRecord(name: "spec")).parentAddress == Self.parent)
        #expect(stored(PaneRecord(name: "spec", parentAddress: "id-air/t9")).parentAddress == "id-air/t9")
        let older = stored(PaneRecord(name: "spec", parent: 5))
        #expect(older.parentAddress == nil && older.parent == 5 && older.parentUnconfirmed)
    }

    @Test func aPageThatOutlivesItsParentStillDoes_afterAnOlderAppWroteItWithNoRecord() {
        let shown = PaneRecord(parentAddress: Self.parent, outlivesParent: true)
        let written = Doc.Terminal(cwd: "/", page: Doc.Page(url: "", token: 40))

        let page = handle(40, written.pageRecord(replacing: shown))

        #expect(page.record.parentAddress == Self.parent)
        #expect(WindowControlCoordinator.closingPages(ofEnded: [Self.parent], pages: [page]).isEmpty)
    }

    @Test func aPagesAnswersStillGoToItsParent_whenARelaunchOnlyChangedThatParentsToken() {
        let restored = PaneRecord(parentAddress: Self.parent)
        #expect(restored.hasSameParent(as: PaneRecord(parent: 15, parentAddress: Self.parent)))
        #expect(!restored.hasSameParent(as: PaneRecord(parent: 15, parentAddress: "id-air/t9")))
        #expect(!restored.hasSameParent(as: PaneRecord(parent: 15)))
        #expect(PaneRecord(parent: 15).hasSameParent(as: PaneRecord(parent: 15)))
        #expect(!PaneRecord(parent: 15).hasSameParent(as: PaneRecord(parent: 16)))
    }
}

@Suite(.leakChecked)
@MainActor
final class PageParentCheckTests {
    private var parents: Set<String> = ["id-air/t7", "id-air/t8"]
    private var ended: Set<String> = []
    private var asked: [Set<String>] = []
    private var closed: [Set<String>] = []
    private var whileAsking: @MainActor () -> Void = {}

    private lazy var check = PageParentCheck(
        parents: { [unowned self] in parents },
        ended: { [unowned self] in
            asked.append($0)
            whileAsking()
            return $0.intersection(ended)
        },
        close: { [unowned self] in closed.append($0) })

    @Test func onlyAParentItsServerSaysEndedClosesItsPages() async {
        await check.run().value
        #expect(closed.isEmpty, "a parent no server spoke for closed its pages")

        ended = ["id-air/t7"]
        await check.run().value
        #expect(closed == [["id-air/t7"]])
    }

    @Test func aMachineThatConnectsDuringACheckIsAskedOnceThatOneAnswers() async {
        whileAsking = { [unowned self] in
            whileAsking = {}
            ended = ["id-air/t8"]
            parents = ["id-air/t8"]
            check.run()
        }

        await check.run().value

        #expect(asked == [["id-air/t7", "id-air/t8"], ["id-air/t8"]])
        #expect(closed == [["id-air/t8"], ["id-air/t8"]])
    }

    @Test func noPageWithAParentAsksNothing() async {
        parents = []
        await check.run().value
        #expect(asked.isEmpty)
    }
}
