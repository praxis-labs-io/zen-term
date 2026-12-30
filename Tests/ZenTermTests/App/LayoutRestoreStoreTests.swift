import Foundation
import LayoutKit
import TerminalKit
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct LayoutRestoreStoreTests {
    private typealias Doc = LayoutDocument

    private func at(_ address: String) -> Doc.Terminal { Doc.Terminal(cwd: "/", terminal: address) }

    private func document(core: String?) -> Doc {
        let tab = Doc.Tab(
            key: UUID(), name: nil,
            panes: .split(axis: .vertical, ratio: 0.5, a: .leaf(at("t1")), b: .leaf(at("t2"))),
            drawers: Doc.Drawers(bottom: at("t3"), right: nil), floats: [])
        let workspace = Doc.Workspace(
            key: UUID(), folder: "/", configured: false, name: nil, pinnedName: nil, worktree: nil,
            tabs: [tab])
        return Doc(workspaces: [workspace], core: core)
    }

    private func running(_ address: String) -> [LiveTerminal] {
        [LiveTerminal(address: address, cwd: "/", labels: [:])]
    }

    @Test func aLayoutFromAnotherStoreStartsEveryPaneFresh() throws {
        let restore = LayoutRestore(
            document: document(core: "old"), live: running("t1"), endedForGood: ["t2"], core: "new", views: [],
            configs: [], repoRoot: { _ in nil })

        let tab = try #require(restore.windows.first?.workspaces.first?.layout.tabs.first)
        guard case .split(_, _, .leaf(let a), .leaf(let b)) = tab.panes else {
            Issue.record("a pane closed: \(tab.panes)")
            return
        }
        #expect([a, b, tab.drawers.bottom].map { $0?.terminal } == [nil, nil, nil])
        #expect([a, b].map(\.pane) == [nil, nil], "a fresh pane took the other store's token")
        #expect(restore.orphans.map(\.terminal.terminal) == ["t1"], "the new store's terminal is not that pane's")
    }

    @Test func onlyTheSameStoresUnlistedAddressesAreChecked() {
        let listed = RelaunchTerminals(live: running("t1"), endedForGood: ["t2"], core: "same")

        #expect(LayoutRestore.addressesMissing(from: listed, in: document(core: "same")) == ["t3"])
        #expect(LayoutRestore.addressesMissing(from: listed, in: document(core: nil)) == ["t3"])
        #expect(LayoutRestore.addressesMissing(from: listed, in: document(core: "old")).isEmpty)
    }

    @Test func addressesMissingLeavesOutAnotherMachinesTerminals() {
        let tab = Doc.Tab(
            key: UUID(), name: nil,
            panes: .split(axis: .vertical, ratio: 0.5, a: .leaf(at("t1")), b: .leaf(at("work-dev/t7"))),
            drawers: Doc.Drawers(bottom: at("t3"), right: at("omakase-xps/t9")), floats: [])
        let workspace = Doc.Workspace(
            key: UUID(), folder: "/", configured: false, name: nil, pinnedName: nil, worktree: nil,
            tabs: [tab])
        let listed = RelaunchTerminals(live: running("t1"), core: "same")

        #expect(LayoutRestore.addressesMissing(from: listed, in: Doc(workspaces: [workspace], core: "same")) == ["t3"])
    }

    @Test func aPaneWhoseTerminalTheServerRemovedCloses() throws {
        let restore = LayoutRestore(
            document: document(core: "same"), live: running("t1"), removed: ["t2"], core: "same", views: [],
            configs: [], repoRoot: { _ in nil })

        let tab = try #require(restore.windows.first?.workspaces.first?.layout.tabs.first)
        #expect(tab.panes == .leaf(at("t1")))
    }

    @Test func anotherMachinesWorkspacesRestoreOnThatMachine_keepingTheirTerminalsAndRecords() throws {
        let record = PaneRecord(name: "agent", parent: 3)
        let airTerminal = Doc.Terminal(cwd: "/", terminal: "air/t7", record: record)
        let air = Doc.Workspace(
            key: UUID(), folder: "/", configured: false, name: nil, pinnedName: nil, worktree: nil,
            tabs: [Doc.Tab(key: UUID(), name: nil, panes: .leaf(airTerminal), drawers: Doc.Drawers(), floats: [])])

        let restore = LayoutRestore(
            document: document(core: "old"),
            elsewhere: [LayoutRestore.MachineWorkspaces(machineID: "id-air", name: "air", workspaces: [air])],
            live: running("t1"), core: "new", views: [], configs: [], repoRoot: { _ in nil })

        let workspaces = try #require(restore.windows.first?.workspaces)
        #expect(workspaces.map(\.machineID) == [nil, "id-air"])
        let restored = try #require(workspaces.last?.layout.tabs.first?.panes.terminals.first)
        #expect(restored.terminal == "air/t7", "another store's core forgot the other machine's terminal")
        #expect(restored.record == airTerminal.record, "the pane's name and parent left the other machine's document")
        #expect(restored.pane == nil, "a pane took the other machine's token")
    }

    @Test func aRunningTerminalHereNeverLandsInAnotherMachinesWorkspace() {
        let folder = FileManager.default.temporaryDirectory.path
        let air = Doc.Workspace(
            key: UUID(), folder: folder, configured: true, name: nil, pinnedName: nil, worktree: nil,
            tabs: [Doc.Tab(key: UUID(), name: nil, panes: .leaf(at("air/t7")), drawers: Doc.Drawers(), floats: [])])

        let restore = LayoutRestore(
            document: Doc(workspaces: []),
            elsewhere: [LayoutRestore.MachineWorkspaces(machineID: "id-air", name: "air", workspaces: [air])],
            live: [LiveTerminal(address: "t1", cwd: folder, labels: [:])], views: [], configs: [],
            repoRoot: { _ in nil })

        #expect(restore.orphans.map(\.workspace) == [nil])
    }

    @Test func anotherMachinesWorkspaceKeepsItsConfiguredFlagAndWorktree_whateverThisMacsConfigsSay() throws {
        let worktree = Doc.Worktree(parentTitle: "App on air", parentFolder: "/repo", name: "feature")
        let air = Doc.Workspace(
            key: UUID(), folder: "/repo-feature", configured: true, name: nil, pinnedName: nil, worktree: worktree,
            tabs: [Doc.Tab(key: UUID(), name: nil, panes: .leaf(at("air/t7")), drawers: Doc.Drawers(), floats: [])])
        let local = Workspace(title: "App here", path: URL(fileURLWithPath: "/repo"), tabs: [], env: [:])

        let restore = LayoutRestore(
            document: Doc(workspaces: []),
            elsewhere: [LayoutRestore.MachineWorkspaces(machineID: "id-air", name: "air", workspaces: [air])],
            live: [], views: [], configs: [local], repoRoot: { _ in URL(fileURLWithPath: "/elsewhere") })

        let restored = try #require(restore.windows.first?.workspaces.first)
        #expect(restored.isConfigured)
        #expect(restored.origin?.parent.title == "App on air")
        #expect(restored.origin?.path == URL(fileURLWithPath: "/repo-feature"))
    }
}
