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
            mayPlaceAppeared: { true }, settling: settling, clock: clock, list: list, core: { _ in "own-core" })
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

    @Test func aRelaunch_leavesAConnectedMachinesTerminalsToItsOwnLayout_thenPlacesAndPassesThem() async {
        server.machinesChanged([air], at: 0)
        let tab = UUID()
        let window = RecordingOrphanAdopter()
        window.tabs = [tab]
        let scratch = Self.tool("air/t1", tab: tab, startedBy: "own-core")
        let secondScratch = Self.tool("air/t2", tab: tab, startedBy: "own-core")
        let untabbedScratch = Self.tool("air/t3", tab: nil, startedBy: "own-core")
        let toolFloat = Self.tool("air/t4", "lazygit", tab: tab, startedBy: "own-core")
        let theirScratch = Self.tool("air/t5", tab: UUID(), startedBy: "their-core")
        let theirToolFloat = Self.tool("air/t6", "lazygit", tab: tab, startedBy: "their-core")
        let unlabeled = Self.tool("air/t8", "lazygit", tab: tab, startedBy: nil)
        let float = LiveTerminal(
            address: "air/t7", cwd: "/",
            labels: ServerLabel.forPane(tab: tab, workspace: nil).merging([ServerLabel.place: "float"]) { $1 })
        let tools = [scratch, secondScratch, untabbedScratch, toolFloat, theirScratch, theirToolFloat, unlabeled]
        var airSettling = LayoutSync.Settling.unknown
        let placer = placer(
            in: window, settling: { $0 == "air-core" ? airSettling : .unknown }, list: { _ in tools + [float] })

        placer.place(
            LayoutRestore(
                document: LayoutDocument(workspaces: []), live: [], liveElsewhere: tools + [float], views: [],
                configs: []))

        #expect(window.placed.isEmpty, "the restore placed a terminal by a cached copy of its machine's tabs")
        #expect(window.adoptedScratch.isEmpty, "the restore placed a Scratch by a cached copy of its machine's tabs")
        #expect(!tools.contains { server.isWithheld($0.address) }, "the restore ended by a cached copy of the tabs")

        airSettling = .settled(LayoutDocument(workspaces: []))
        await placeAppeared(placer)

        #expect(window.placed.map(\.address) == [float.address], "the listing missed another machine's terminal")
        #expect(
            window.adoptedScratch == [scratch.address, secondScratch.address],
            "a machine's Scratch never went to its tab")
        #expect(!server.isWithheld(secondScratch.address), "the pass ended a second Scratch its tab took")
        #expect(server.isWithheld(untabbedScratch.address), "a Scratch with no tab kept running")
        #expect(server.isWithheld(toolFloat.address), "a machine's leftover tool float kept running")
        #expect(!server.isWithheld(theirScratch.address), "the pass ended another app's Scratch")
        #expect(!server.isWithheld(theirToolFloat.address), "the pass ended another app's tool float")
        #expect(!server.isWithheld(unlabeled.address), "the pass ended a tool float no app claims")
    }

    @Test func aMachineThatConnectsAfterTheRestore_getsItsPassOnceItsLayoutShows_andOnlyOnce() async {
        let tab = UUID()
        let window = RecordingOrphanAdopter()
        window.tabs = [tab]
        let scratch = Self.tool("air/t1", tab: tab, startedBy: "own-core")
        let toolFloat = Self.tool("air/t2", "lazygit", tab: tab, startedBy: "own-core")
        let theirToolFloat = Self.tool("air/t3", "lazygit", tab: tab, startedBy: "their-core")
        let later = Self.tool("air/t4", "lazygit", tab: tab, startedBy: "own-core")
        let running = [scratch, toolFloat, theirToolFloat]
        var live = running
        var airSettling = LayoutSync.Settling.unknown
        let placer = placer(in: window, settling: { $0 == "air-core" ? airSettling : .unknown }, list: { _ in live })
        placer.place(LayoutRestore(document: LayoutDocument(workspaces: []), live: [], views: [], configs: []))
        server.machinesChanged([air], at: 0)

        await placeAppeared(placer)
        #expect(window.adoptedScratch.isEmpty, "a Scratch was placed before its machine's tabs showed")
        #expect(!server.isWithheld(toolFloat.address), "a tool float ended before its machine's tabs showed")

        airSettling = .settled(LayoutDocument(workspaces: []))
        live = []
        await placeAppeared(placer)
        #expect(clock.hasPendingWork, "a listing the machine missed was never retried")
        live = running
        await placeAppeared(placer)
        #expect(window.adoptedScratch == [scratch.address], "a listing the machine missed used up its pass")
        #expect(server.isWithheld(toolFloat.address), "a late machine's leftover tool float kept running")
        #expect(!server.isWithheld(theirToolFloat.address), "the late pass ended another app's tool float")

        live.append(later)
        await placeAppeared(placer)
        #expect(window.adoptedScratch == [scratch.address], "the late pass ran a second time")
        #expect(!server.isWithheld(later.address), "the late pass ran a second time")
    }

    @Test func aMachineThatListsNothing_stopsWaitingForItsPass_afterAFewListings() async {
        server.machinesChanged([air], at: 0)
        var live: [LiveTerminal] = []
        let placer = placer(
            in: RecordingOrphanAdopter(), settling: { _ in .settled(LayoutDocument(workspaces: [])) },
            list: { _ in live })

        for _ in 0..<3 { await placeAppeared(placer) }
        let started = Self.tool("air/t1", "lazygit", tab: UUID(), startedBy: "own-core")
        live = [started]
        await placeAppeared(placer)

        #expect(!server.isWithheld(started.address), "a machine that ran nothing kept its pass open")
        #expect(!clock.hasPendingWork, "a machine that ran nothing kept the placer listing")
    }
}
