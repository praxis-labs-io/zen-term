import Foundation
import ServerKit
import ServerTestSupport
import Testing
import ZenTermTestSupport

@testable import TerminalKit
@testable import ZenTerm

@Suite(
    .serialized, .enabled(if: FileManager.default.isExecutableFile(atPath: TestServerRoot.executable.path)), .testServer
)
struct OrphanPlacerTests {
    private static let serverTimeout = TestServerRoot.answerTimeout

    private final class RecordingAdopter: OrphanAdopter {
        struct Placed: Equatable {
            let address: String?
            let placement: OrphanPlacement
            let workspace: UUID?
        }

        var tabs: Set<UUID> = []
        var workspaces: Set<UUID> = []
        var holdsRecoveredWorkspace = false
        var configuredFolders: [(UUID, URL)] = []
        var reattaching: Set<String> = []
        private(set) var placed: [Placed] = []
        private(set) var adoptedScratch: [String] = []

        func awaitsReattach(to address: String) -> Bool { reattaching.contains(address) }

        func adopt(_ orphan: LayoutRestore.Orphan, into placement: OrphanPlacement) -> Bool {
            switch placement {
            case .itsTab: guard let tab = orphan.tab, tabs.contains(tab) else { return false }
            case .itsWorkspace: guard let key = orphan.workspace, workspaces.contains(key) else { return false }
            case .activeWorkspace, .recoveredWorkspace: break
            }
            placed.append(Placed(address: orphan.terminal.terminal, placement: placement, workspace: orphan.workspace))
            return true
        }

        func adoptScratch(_ address: String, forTab key: UUID) -> Bool {
            guard tabs.contains(key) else { return false }
            adoptedScratch.append(address)
            return true
        }
    }

    private final class Session {
        let root: TestServerRoot
        let server: TerminalServer
        let probe: ServerConnection
        var adopters: [RecordingAdopter] = []
        var mayPlace = true
        private(set) lazy var placer = OrphanPlacer(
            server: { [server] in server }, adopters: { [unowned self] in adopters }, isOnlyInstance: { true },
            mayPlaceAppeared: { [unowned self] in mayPlace })

        init() throws {
            root = try #require(TestServerRoot.current)
            server = root.terminalServer()
            probe = ServerConnection(endpoint: root.endpoint)
        }

        deinit { probe.close() }

        func sleeper(
            _ argv: [String] = ["/bin/sleep", "300"], in cwd: URL? = nil, labels: [String: String] = [:]
        ) async throws -> ServerTerminal {
            try await probe.connect()
            return try await probe.run(TerminalRunRequest(argv: argv, cwd: (cwd ?? root.scratch).path, labels: labels))
        }

        func placeAppeared() async {
            placer.placeAppeared()
            await waitUntil("the placement pass to finish", timeout: OrphanPlacerTests.serverTimeout) {
                !placer.isPlacing
            }
        }

        func isLive(_ address: String) async throws -> Bool { try await probe.terminal(address).isLive }
    }

    private static func token() -> String { String(9_000_000 + Int.random(in: 0..<100_000)) }

    @Test func aTerminalLabeledWithATab_goesAsAFloatToTheWindowHoldingThatTab() async throws {
        let session = try Session()
        let tab = UUID()
        let (other, holder) = (RecordingAdopter(), RecordingAdopter())
        holder.tabs = [tab]
        session.adopters = [other, holder]

        let started = try await session.sleeper(labels: [
            ServerLabel.workspace: UUID().uuidString, ServerLabel.tab: tab.uuidString, ServerLabel.pane: Self.token(),
        ])
        await session.placeAppeared()

        #expect(holder.placed.map(\.address) == [started.address])
        #expect(holder.placed.map(\.placement) == [.itsTab])
        #expect(other.placed.isEmpty)
    }

    @Test func unlabeledTerminals_shareTheWindowHoldingRecovered_evenWhenItIsNotTheFirst() async throws {
        let session = try Session()
        let (first, recovered) = (RecordingAdopter(), RecordingAdopter())
        recovered.holdsRecoveredWorkspace = true
        session.adopters = [first, recovered]

        let one = try await session.sleeper()
        let two = try await session.sleeper()
        await session.placeAppeared()

        #expect(Set(recovered.placed.map(\.address)) == [one.address, two.address])
        #expect(recovered.placed.map(\.placement) == [.recoveredWorkspace, .recoveredWorkspace])
        #expect(first.placed.isEmpty)
    }

    @Test func anUnlabeledTerminalInsideConfiguredWorkspaces_goesToTheDeepestOne() async throws {
        let session = try Session()
        let outer = session.root.scratch.appendingPathComponent("outer")
        let inner = outer.appendingPathComponent("inner")
        let source = inner.appendingPathComponent("src")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let (outerKey, innerKey) = (UUID(), UUID())
        let window = RecordingAdopter()
        window.workspaces = [outerKey, innerKey]
        window.configuredFolders = [(outerKey, outer), (innerKey, inner)]
        session.adopters = [window]

        let started = try await session.sleeper(in: source)
        await session.placeAppeared()

        #expect(
            window.placed
                == [RecordingAdopter.Placed(address: started.address, placement: .itsWorkspace, workspace: innerKey)])
    }

    @Test func aTerminalTheAppIsEnding_isNotPlaced_butOneStartedAfterIs() async throws {
        let session = try Session()
        let window = RecordingAdopter()
        session.adopters = [window]
        let stubborn = try await session.sleeper(["/bin/sh", "-c", "trap '' HUP TERM; exec /bin/sleep 300"])

        session.server.end(stubborn.address)
        #expect(session.server.isWithheld(stubborn.address))
        let next = try await session.sleeper()
        await session.placeAppeared()

        #expect(window.placed.map(\.address) == [next.address], "a terminal the app is ending was placed")
        await waitUntil("the ended terminal to end", timeout: Self.serverTimeout) {
            try await !session.isLive(stubborn.address)
        }
    }

    @Test func whilePlacingIsNotAllowed_noTerminalIsPlaced_andOnceItIs_everyUnshownOneIs() async throws {
        let session = try Session()
        let window = RecordingAdopter()
        session.adopters = [window]
        session.mayPlace = false

        let theirs = try await session.sleeper()
        await session.placeAppeared()
        #expect(window.placed.isEmpty, "another instance's terminal was placed here")

        session.mayPlace = true
        session.placer.placeAppeared()
        session.mayPlace = false
        await waitUntil("the listing begun before the stop to finish", timeout: Self.serverTimeout) {
            !session.placer.isPlacing
        }
        #expect(window.placed.isEmpty, "a listing that finished after placing stopped placed a terminal")

        session.mayPlace = true
        let later = try await session.sleeper()
        await session.placeAppeared()

        #expect(Set(window.placed.map(\.address)) == [theirs.address, later.address])
    }

    @Test func aRelaunch_placesATabsTerminalInItsTab_aPaneOneInTheActiveWorkspace_andEndsAScratchWithNoTab()
        async throws
    {
        let session = try Session()
        let (workspace, tab) = (UUID(), UUID())
        let window = RecordingAdopter()
        window.tabs = [tab]
        session.adopters = [window]
        let labeled = try await session.sleeper(labels: [
            ServerLabel.workspace: workspace.uuidString, ServerLabel.tab: tab.uuidString,
            ServerLabel.pane: Self.token(),
        ])
        let unlabeled = try await session.sleeper(labels: [ServerLabel.pane: Self.token()])
        let scratch = try await session.sleeper(labels: [
            ServerLabel.workspace: workspace.uuidString, ServerLabel.tool: ServerLabel.scratchTool,
        ])
        let listed = try await session.server.relaunchTerminals()

        session.placer.place(
            LayoutRestore(document: LayoutDocument(workspaces: []), live: listed.live, views: [], configs: []))

        #expect(window.placed.first { $0.address == labeled.address }?.placement == .itsTab)
        #expect(window.placed.first { $0.address == unlabeled.address }?.placement == .activeWorkspace)
        #expect(!window.placed.contains { $0.address == scratch.address })
        await waitUntil("the scratch terminal no tab takes to end", timeout: Self.serverTimeout) {
            try await !session.isLive(scratch.address)
        }
    }

    @Test func aRelaunchWhileAnotherInstanceRuns_takesOnlyItsOwnTabsTerminalsAndScratch_andEndsNone() {
        let server = TerminalServer(executable: URL(fileURLWithPath: "/nonexistent/zenterm-server"), session: nil)
        let ownTab = UUID()
        let window = RecordingAdopter()
        window.tabs = [ownTab]
        window.holdsRecoveredWorkspace = true
        var isOnlyInstance = false
        let placer = OrphanPlacer(
            server: { server }, adopters: { [window] }, isOnlyInstance: { isOnlyInstance }, mayPlaceAppeared: { true })
        let workspace = UUID().uuidString
        func scratch(_ address: String, tab: UUID?) -> LiveTerminal {
            var labels = [ServerLabel.workspace: workspace, ServerLabel.tool: ServerLabel.scratchTool]
            labels[ServerLabel.tab] = tab?.uuidString
            return LiveTerminal(address: address, cwd: "/", labels: labels)
        }
        let ownFloat = LiveTerminal(
            address: "own-float", cwd: "/",
            labels: [ServerLabel.workspace: workspace, ServerLabel.tab: ownTab.uuidString])
        let theirs = LiveTerminal(address: "theirs", cwd: "/", labels: [:])
        let ownScratch = scratch("own-scratch", tab: ownTab)
        let theirScratch = scratch("their-scratch", tab: UUID())
        let theirStrayScratch = scratch("their-stray-scratch", tab: nil)
        let restore = LayoutRestore(
            document: LayoutDocument(workspaces: []),
            live: [ownFloat, theirs, ownScratch, theirScratch, theirStrayScratch], views: [], configs: [])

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
    }

    @Test func aLateRestore_leavesAScratchTheWindowHoldsAlready_neitherAdoptedNorEnded() {
        let server = TerminalServer(executable: URL(fileURLWithPath: "/nonexistent/zenterm-server"), session: nil)
        let tab = UUID()
        let window = RecordingAdopter()
        window.tabs = [tab]
        window.reattaching = ["held-scratch"]
        let placer = OrphanPlacer(
            server: { server }, adopters: { [window] }, isOnlyInstance: { true }, mayPlaceAppeared: { true })
        let held = LiveTerminal(
            address: "held-scratch", cwd: "/",
            labels: [ServerLabel.tab: tab.uuidString, ServerLabel.tool: ServerLabel.scratchTool])

        placer.place(LayoutRestore(document: LayoutDocument(workspaces: []), live: [held], views: [], configs: []))

        #expect(window.adoptedScratch.isEmpty, "the late restore gave the tab's own Scratch to it again")
        #expect(!server.isWithheld(held.address), "the late restore ended the Scratch the tab holds")
    }
}
