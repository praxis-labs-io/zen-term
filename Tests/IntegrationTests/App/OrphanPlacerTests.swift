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
