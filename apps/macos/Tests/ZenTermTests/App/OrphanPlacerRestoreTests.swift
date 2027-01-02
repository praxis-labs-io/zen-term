import Foundation
import LayoutKit
import ServerKit
import Testing
import ZenTermTestSupport

@testable import TerminalKit
@testable import ZenTerm
@testable import ZenTermAppTestSupport

@Suite(.leakChecked)
@MainActor
struct OrphanPlacerRestoreTests {
    @Test func aRelaunchWhileAnotherInstanceRuns_takesOnlyItsOwnTabsTerminalsAndScratch_andEndsNone() {
        let server = TerminalServer(executable: URL(fileURLWithPath: "/nonexistent/zenterm-server"), session: nil)
        let ownTab = UUID()
        let window = RecordingOrphanAdopter()
        window.tabs = [ownTab]
        window.holdsRecoveredWorkspace = true
        var isOnlyInstance = false
        let placer = OrphanPlacer(
            server: { server }, adopters: { [window] }, isOnlyInstance: { isOnlyInstance }, mayPlaceAppeared: { true },
            settling: { _ in .unknown })
        let workspace = UUID().uuidString
        func scratch(_ address: String, tab: UUID?) -> LiveTerminal {
            var labels = [ServerLabel.workspace: workspace, ServerLabel.tool: ServerLabel.scratchTool]
            labels[ServerLabel.tab] = tab?.uuidString
            return LiveTerminal(address: address, cwd: "/", labels: labels)
        }
        let ownFloat = LiveTerminal(
            address: "own-float", cwd: "/",
            labels: [
                ServerLabel.workspace: workspace, ServerLabel.tab: ownTab.uuidString, ServerLabel.place: "float",
            ])
        let theirs = LiveTerminal(address: "theirs", cwd: "/", labels: [:])
        let ownScratch = scratch("own-scratch", tab: ownTab)
        let theirScratch = scratch("their-scratch", tab: UUID())
        let theirStrayScratch = scratch("their-stray-scratch", tab: nil)
        let toolFloat = LiveTerminal(
            address: "tool-float", cwd: "/", labels: ServerLabel.forTool("lazygit", tab: ownTab, workspace: nil))
        let restore = LayoutRestore(
            document: LayoutDocument(workspaces: []),
            live: [ownFloat, theirs, ownScratch, theirScratch, theirStrayScratch, toolFloat], views: [], configs: [])

        placer.place(restore)

        #expect(window.placed.map(\.address) == [ownFloat.address], "the relaunch took the other instance's terminal")
        #expect(window.adoptedScratch == [ownScratch.address], "the relaunch left its own tab's Scratch unadopted")
        #expect(!server.isWithheld(theirScratch.address), "the relaunch ended the other instance's Scratch")
        #expect(!server.isWithheld(theirStrayScratch.address), "the relaunch ended the other instance's stray Scratch")

        isOnlyInstance = true
        placer.place(restore)

        #expect(window.placed.contains { $0.address == theirs.address }, "the only instance left a terminal unplaced")
        #expect(server.isWithheld(theirScratch.address), "the only instance kept a Scratch no tab takes")
        #expect(server.isWithheld(theirStrayScratch.address), "the only instance kept a stray Scratch")
        #expect(!window.placed.contains { $0.address == toolFloat.address }, "a tool float came back as a pane")
        #expect(server.isWithheld(toolFloat.address), "the only instance kept a tool float's terminal")
    }

    @Test func aLateRestore_leavesAScratchTheWindowHoldsAlready_neitherAdoptedNorEnded() {
        let server = TerminalServer(executable: URL(fileURLWithPath: "/nonexistent/zenterm-server"), session: nil)
        let tab = UUID()
        let window = RecordingOrphanAdopter()
        window.tabs = [tab]
        window.reattaching = ["held-scratch"]
        let placer = OrphanPlacer(
            server: { server }, adopters: { [window] }, isOnlyInstance: { true }, mayPlaceAppeared: { true },
            settling: { _ in .unknown })
        let held = LiveTerminal(
            address: "held-scratch", cwd: "/",
            labels: [ServerLabel.tab: tab.uuidString, ServerLabel.tool: ServerLabel.scratchTool])

        placer.place(LayoutRestore(document: LayoutDocument(workspaces: []), live: [held], views: [], configs: []))

        #expect(window.adoptedScratch.isEmpty, "the late restore gave the tab's own Scratch to it again")
        #expect(!server.isWithheld(held.address), "the late restore ended the Scratch the tab holds")
    }
}
