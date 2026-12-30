import Foundation
import LayoutKit
import ServerKit
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import TerminalKit
@testable import ZenTerm

@Suite(.leakChecked)
struct PaneTokenFromLabelTests {
    private typealias Doc = LayoutDocument

    private func workspace(_ terminals: [Doc.Terminal]) -> Doc.Workspace {
        let panes = terminals.dropFirst().reduce(Doc.Pane.leaf(terminals[0])) { tree, terminal in
            .split(axis: .vertical, ratio: 0.5, a: tree, b: .leaf(terminal))
        }
        let tab = Doc.Tab(
            key: UUID(), name: nil, panes: panes, drawers: Doc.Drawers(bottom: nil, right: nil), floats: [])
        return Doc.Workspace(
            key: UUID(), folder: "/", configured: false, name: nil, pinnedName: nil, worktree: nil, tabs: [tab])
    }

    private func tokens(_ document: Doc) -> [Int?] {
        document.workspaces.flatMap { $0.tabs.flatMap(\.terminals) }.map(\.pane)
    }

    @Test func aPaneAnotherMacAdded_takesTheTokenItsTerminalsLabelCarries_andAKnownTokenStays() {
        let document = Doc(workspaces: [
            workspace([
                Doc.Terminal(cwd: nil, terminal: "air/t5"),
                Doc.Terminal(cwd: nil, terminal: "air/t6", pane: 7),
                Doc.Terminal(cwd: nil, terminal: "air/t8"),
            ])
        ])
        let live = [
            LiveTerminal(address: "air/t5", cwd: "/", labels: [ServerLabel.pane: "41"]),
            LiveTerminal(address: "air/t6", cwd: "/", labels: [ServerLabel.pane: "42"]),
            LiveTerminal(address: "air/t8", cwd: "/", labels: [:]),
        ]

        #expect(tokens(document.takingTokens(from: live)) == [41, 7, nil])
    }

    @Test func anotherMachinesWorkspaceRestored_keepsEachPanesLabeledToken_andTakesNoneOfItsTerminalsAsOrphans() {
        let added = workspace([Doc.Terminal(cwd: nil, terminal: "air/t5"), Doc.Terminal(cwd: nil, terminal: "air/t9")])
        let live = [LiveTerminal(address: "air/t5", cwd: "/", labels: [ServerLabel.pane: "41"])]

        let restore = LayoutRestore(
            document: Doc(workspaces: []),
            elsewhere: [LayoutRestore.MachineWorkspaces(machineID: "air", name: "air", workspaces: [added])],
            live: [], liveElsewhere: live + [LiveTerminal(address: "air/t11", cwd: "/", labels: [:])], views: [],
            configs: [])

        let restored = restore.windows.flatMap(\.workspaces).map(\.layout)
        #expect(tokens(Doc(workspaces: restored)) == [41, nil])
        #expect(restore.orphans.isEmpty)
        #expect(restore.closedWithTab.isEmpty)
    }
}
