import Foundation
import LayoutKit
import ServerKit
import ServerTestSupport
import Testing
import ZenTermTestSupport

@testable import TerminalKit
@testable import ZenTerm
@testable import ZenTermAppTestSupport

@Suite(
    .leakChecked,
    .serialized, .enabled(if: FileManager.default.isExecutableFile(atPath: TestServerRoot.executable.path)), .testServer
)
@MainActor
struct OrphanPlacerTests {
    private static let serverTimeout = TestServerRoot.answerTimeout

    @MainActor
    private final class Session {
        let root: TestServerRoot
        let server: TerminalServer
        let probe: ServerConnection
        var adopters: [RecordingOrphanAdopter] = []
        var mayPlace = true
        var isOnlyInstance = true
        private(set) lazy var placer = OrphanPlacer(
            server: { [server] in server }, adopters: { [unowned self] in adopters },
            isOnlyInstance: { [unowned self] in isOnlyInstance },
            mayPlaceAppeared: { [unowned self] in mayPlace }, settling: { _ in .unknown })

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
        let (other, holder) = (RecordingOrphanAdopter(), RecordingOrphanAdopter())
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

    @Test(arguments: [true, false])
    func placingOneTerminal_adoptsOnlyThatOne_thenAnswers_evenBesideAnotherInstance(onlyInstance: Bool) async throws {
        let session = try Session()
        session.isOnlyInstance = onlyInstance
        let holder = RecordingOrphanAdopter()
        let tab = UUID()
        holder.tabs = [tab]
        session.adopters = [holder]
        let labels = [ServerLabel.tab: tab.uuidString, ServerLabel.place: "float"]
        let named = try await session.sleeper(labels: labels.merging([ServerLabel.pane: Self.token()]) { $1 })
        _ = try await session.sleeper(labels: labels.merging([ServerLabel.pane: Self.token()]) { $1 })

        var answered = false
        session.placer.place(named.address) { answered = true }
        await waitUntil("the placement to answer", timeout: Self.serverTimeout) { answered }

        #expect(holder.placed.map(\.address) == [named.address])
    }

    @Test func placingOneTerminal_opensItsNewWorkspaceInTheWindowItPrefers() async throws {
        let session = try Session()
        let (first, preferred) = (RecordingOrphanAdopter(), RecordingOrphanAdopter())
        session.adopters = [first, preferred]
        let made = try await session.sleeper(labels: [
            ServerLabel.place: "workspace", ServerLabel.workspace: UUID().uuidString,
            ServerLabel.tab: UUID().uuidString, ServerLabel.pane: Self.token(),
        ])

        var answered = false
        session.placer.place(made.address, preferring: preferred) { answered = true }
        await waitUntil("the placement to answer", timeout: Self.serverTimeout) { answered }

        #expect(preferred.placed.map(\.placement) == [.newWorkspace])
        #expect(first.placed.isEmpty)
    }

    @Test func unlabeledTerminals_shareTheWindowHoldingRecovered_evenWhenItIsNotTheFirst() async throws {
        let session = try Session()
        let (first, recovered) = (RecordingOrphanAdopter(), RecordingOrphanAdopter())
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
        let window = RecordingOrphanAdopter()
        window.workspaces = [outerKey, innerKey]
        window.configuredFolders = [(outerKey, outer), (innerKey, inner)]
        session.adopters = [window]

        let started = try await session.sleeper(in: source)
        await session.placeAppeared()

        let expected = RecordingOrphanAdopter.Placed(
            address: started.address, placement: .itsWorkspace, workspace: innerKey)
        #expect(window.placed == [expected])
    }

    @Test func aTerminalTheAppIsEnding_isNotPlaced_butOneStartedAfterIs() async throws {
        let session = try Session()
        let window = RecordingOrphanAdopter()
        session.adopters = [window]
        let stubborn = try await session.sleeper(["/bin/sh", "-c", "trap '' HUP TERM; exec /bin/sleep 300"])

        session.server.end(stubborn.address, by: .agent)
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
        let window = RecordingOrphanAdopter()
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
        let window = RecordingOrphanAdopter()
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
}
