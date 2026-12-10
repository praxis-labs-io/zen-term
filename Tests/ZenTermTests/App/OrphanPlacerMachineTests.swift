import Foundation
import LayoutKit
import ServerKit
import Testing
import ZenTermTestSupport

@testable import TerminalKit
@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct OrphanPlacerMachineTests {
    private let server = TerminalServer(executable: URL(fileURLWithPath: "/nonexistent/zenterm-server"), session: nil)
    private let clock = ManualClock()
    private let air = ServerMachine(id: "air-core", name: "air", state: "connected")

    private func placer(
        in window: RecordingOrphanAdopter, settling: @escaping (String?) -> LayoutSync.Settling = { _ in .unknown },
        list: @escaping (TerminalServer) async throws -> [LiveTerminal] = { _ in throw CancellationError() }
    ) -> OrphanPlacer {
        OrphanPlacer(
            server: { [server] in server }, adopters: { [window] }, isOnlyInstance: { true },
            mayPlaceAppeared: { true }, settling: settling, clock: clock, list: list)
    }

    private func placeAppeared(_ placer: OrphanPlacer) async {
        placer.placeAppeared()
        await waitUntil("the placement pass to finish", timeout: .seconds(5)) { !placer.isPlacing }
    }

    private static func tool(
        _ address: String, _ id: String = ServerLabel.scratchTool, tab: UUID?, startedBy core: String?
    ) -> LiveTerminal {
        var labels = ServerLabel.forTool(id, tab: tab, workspace: nil)
        labels[ServerLabel.startedBy] = core
        return LiveTerminal(address: address, cwd: "/", labels: labels)
    }

    @Test func aRelaunch_adoptsAndEndsAConnectedMachinesLeftoverToolsAsThisMacs_butLeavesAnotherAppsAlone() {
        server.machinesChanged([air], at: 0)
        let tab = UUID()
        let window = RecordingOrphanAdopter()
        window.tabs = [tab]
        let placer = placer(in: window)
        let scratch = Self.tool("air/t1", tab: tab, startedBy: "own-core")
        let secondScratch = Self.tool("air/t2", tab: tab, startedBy: "own-core")
        let untabbedScratch = Self.tool("air/t3", tab: nil, startedBy: "own-core")
        let toolFloat = Self.tool("air/t4", "lazygit", tab: tab, startedBy: "own-core")
        let theirScratch = Self.tool("air/t5", tab: UUID(), startedBy: "their-core")
        let theirToolFloat = Self.tool("air/t6", "lazygit", tab: tab, startedBy: "their-core")
        let float = LiveTerminal(
            address: "air/t7", cwd: "/",
            labels: ServerLabel.forPane(tab: tab, workspace: nil).merging([ServerLabel.place: "float"]) { $1 })

        placer.place(
            LayoutRestore(
                document: LayoutDocument(workspaces: []), live: [],
                liveElsewhere: [
                    scratch, secondScratch, untabbedScratch, toolFloat, theirScratch, theirToolFloat, float,
                ],
                coveredMachines: [air.id], core: "own-core", views: [], configs: []))

        #expect(window.placed.map(\.address) == [float.address], "the restore missed another machine's terminal")
        #expect(window.adoptedScratch == [scratch.address], "the restore left a machine's Scratch out of its tab")
        #expect(server.isWithheld(secondScratch.address), "the restore kept a second Scratch for a tab")
        #expect(server.isWithheld(untabbedScratch.address), "the restore kept a Scratch with no tab")
        #expect(server.isWithheld(toolFloat.address), "the restore kept a machine's leftover tool float")
        #expect(!server.isWithheld(theirScratch.address), "the restore ended another app's Scratch")
        #expect(!server.isWithheld(theirToolFloat.address), "the restore ended another app's tool float")
    }

    @Test func aMachineThatConnectsAfterTheRestore_getsItsPassOnceItsLayoutShows_andOnlyOnce() async {
        let tab = UUID()
        let window = RecordingOrphanAdopter()
        window.tabs = [tab]
        let scratch = Self.tool("air/t1", tab: tab, startedBy: nil)
        let toolFloat = Self.tool("air/t2", "lazygit", tab: tab, startedBy: nil)
        let theirToolFloat = Self.tool("air/t3", "lazygit", tab: tab, startedBy: "their-core")
        let later = Self.tool("air/t4", "lazygit", tab: tab, startedBy: nil)
        var live = [scratch, toolFloat, theirToolFloat]
        var airSettling = LayoutSync.Settling.unknown
        let placer = placer(in: window, settling: { $0 == "air-core" ? airSettling : .unknown }, list: { _ in live })
        placer.place(LayoutRestore(document: LayoutDocument(workspaces: []), live: [], views: [], configs: []))
        server.machinesChanged([air], at: 0)

        await placeAppeared(placer)
        #expect(window.adoptedScratch.isEmpty, "a Scratch was placed before its machine's tabs showed")
        #expect(!server.isWithheld(toolFloat.address), "a tool float ended before its machine's tabs showed")

        airSettling = .settled(LayoutDocument(workspaces: []))
        await placeAppeared(placer)
        #expect(window.adoptedScratch == [scratch.address], "a late machine's Scratch never went to its tab")
        #expect(server.isWithheld(toolFloat.address), "a late machine's leftover tool float kept running")
        #expect(!server.isWithheld(theirToolFloat.address), "the late pass ended another app's tool float")

        live.append(later)
        await placeAppeared(placer)
        #expect(window.adoptedScratch == [scratch.address], "the late pass ran a second time")
        #expect(!server.isWithheld(later.address), "the late pass ran a second time")
    }

    @Test func aMachineTheRestoreCovered_getsNoSecondPass() async {
        server.machinesChanged([air], at: 0)
        let toolFloat = Self.tool("air/t2", "lazygit", tab: UUID(), startedBy: nil)
        let placer = placer(
            in: RecordingOrphanAdopter(), settling: { _ in .settled(LayoutDocument(workspaces: [])) },
            list: { _ in [toolFloat] })
        placer.place(
            LayoutRestore(
                document: LayoutDocument(workspaces: []), live: [], coveredMachines: [air.id], views: [], configs: []))

        await placeAppeared(placer)

        #expect(!server.isWithheld(toolFloat.address), "a machine the restore covered had its tools passed again")
    }
}
