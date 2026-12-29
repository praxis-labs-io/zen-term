import ControlProtocol
import Foundation
import LayoutKit
import PaneKit
import ServerKit
import TabKit
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import TerminalKit
@testable import ZenTerm
@testable import ZenTermAppTestSupport

@Suite(.leakChecked)
@MainActor
struct OrphanPlacementTests {
    private let server = TerminalServer(executable: URL(fileURLWithPath: "/nonexistent/zenterm-server"), session: nil)

    private let clock = ManualClock()

    private func placer(
        in windows: RecordingOrphanAdopter..., isOnlyInstance: Bool = true,
        settling: @escaping (String?) -> LayoutSync.Settling = { _ in .unknown },
        mayPlaceAppeared: @escaping () -> Bool = { false },
        list: @escaping (TerminalServer) async throws -> [LiveTerminal] = { _ in throw CancellationError() },
        core: String? = nil
    ) -> OrphanPlacer {
        OrphanPlacer(
            server: { [server] in server }, adopters: { windows }, isOnlyInstance: { isOnlyInstance },
            mayPlaceAppeared: mayPlaceAppeared, settling: settling, clock: clock, list: list, core: { _ in core })
    }

    // A pass after the wait is the scheduled recheck's, once another Mac has had time to record a new tab.
    private func place(
        _ live: [LiveTerminal], in window: RecordingOrphanAdopter, isOnlyInstance: Bool = true,
        settledLayout: LayoutDocument? = nil, afterTheWait: Bool = false, core: String? = nil
    ) {
        let placer = placer(
            in: window, isOnlyInstance: isOnlyInstance,
            settling: { _ in settledLayout.map { .settled($0) } ?? .unknown }, core: core)
        let restore = LayoutRestore(document: LayoutDocument(workspaces: []), live: live, views: [], configs: [])
        placer.place(restore)
        guard afterTheWait else { return }
        clock.advance(by: LayoutRecorder.longestWait)
        placer.place(restore)
    }

    private static func layout(_ workspaces: [(key: UUID, tabs: [UUID])]) -> LayoutDocument {
        LayoutDocument(
            workspaces: workspaces.map { workspace in
                LayoutDocument.Workspace(
                    key: workspace.key, folder: "/", configured: false, name: nil, pinnedName: nil, worktree: nil,
                    tabs: workspace.tabs.map {
                        LayoutDocument.Tab(
                            key: $0, name: nil, panes: .leaf(LayoutDocument.Terminal(cwd: "/", terminal: nil)),
                            drawers: LayoutDocument.Drawers(), floats: [], recipe: nil)
                    })
            })
    }

    private func labels(place: String, tab: UUID? = nil, workspace: UUID? = nil) -> [String: String] {
        ServerLabel.forPane(tab: tab, workspace: workspace).merging([ServerLabel.place: place]) { $1 }
    }

    @Test func aPlaceLabelReadsAsAFloatATabOrASplitBesideAnAddress() {
        #expect(PanePlacement(label: "float") == .float)
        #expect(PanePlacement(label: "tab") == .tab)
        #expect(PanePlacement(label: "workspace") == .workspace)
        #expect(PanePlacement(label: "right:t3") == .beside("t3", .right))
        #expect(PanePlacement(label: "down:core-1/t3") == .beside("core-1/t3", .down))
        #expect(PanePlacement(label: "right:") == nil)
        #expect(PanePlacement(label: "left:t3") == nil)
        #expect(PanePlacement(label: "") == nil)
        #expect(PaneDirection.right.axis == .vertical)
        #expect(PaneDirection.down.axis == .horizontal)
    }

    @Test func aSplitPlacement_opensBesideItsPane_andFallsBackToAFloatOnlyWhenParented() {
        let (tab, workspace) = (UUID(), UUID())
        let window = RecordingOrphanAdopter()
        window.tabs = [tab]
        window.workspaces = [workspace]
        window.splittableAddresses = ["t3"]
        var parented = labels(place: "down:t4", tab: tab, workspace: workspace)
        parented[ServerLabel.parent] = "t4"
        let unparented = LiveTerminal(
            address: "t11", cwd: "/", labels: labels(place: "down:t4", tab: tab, workspace: workspace))

        place(
            [
                LiveTerminal(address: "t9", cwd: "/", labels: labels(place: "right:t3", tab: tab)),
                LiveTerminal(address: "t10", cwd: "/", labels: parented),
                unparented,
            ], in: window)

        #expect(window.placed.map(\.address) == ["t9", "t10"])
        #expect(window.placed.map(\.placement) == [.besidePane, .itsTab])
        #expect(window.placed.first?.beside == "t3")

        place(
            [unparented], in: window, settledLayout: Self.layout([(workspace, [tab])]), afterTheWait: true)

        #expect(window.placed.last?.address == "t11")
        #expect(window.placed.last?.placement == .itsWorkspace)
        #expect(window.placed.last?.tab != tab)
    }

    @Test func aSplitIsOfferedOnlyUnderTheTabKeyItsZenTabGives_evenBesideAnotherInstance() {
        let tab = UUID()
        let window = RecordingOrphanAdopter()
        window.tabs = [tab]
        window.splittableAddresses = ["t3"]

        place(
            [
                LiveTerminal(address: "t9", cwd: "/", labels: labels(place: "right:t3")),
                LiveTerminal(address: "t10", cwd: "/", labels: labels(place: "right:t3", tab: tab)),
            ], in: window, isOnlyInstance: false)

        #expect(window.placed.map(\.address) == ["t10"], "a split went past the tab-only safeguard")
        #expect(window.placed.map(\.placement) == [.besidePane])
    }

    @Test func aFloatOrSplitWhoseTabIsNotHereYet_waitsForIt_whileATabPlacementOpensItsTab() {
        server.machinesChanged([ServerMachine(id: "air-core", name: "air", state: "connected")], at: 0)
        let (missing, workspace) = (UUID(), UUID())
        let window = RecordingOrphanAdopter()
        window.workspaces = [workspace]
        window.holdsRecoveredWorkspace = true

        place(
            [
                LiveTerminal(
                    address: "air/t9", cwd: "/", labels: labels(place: "float", tab: missing, workspace: workspace)),
                LiveTerminal(
                    address: "air/t10", cwd: "/", labels: labels(place: "right:t3", tab: missing, workspace: workspace)),
                LiveTerminal(
                    address: "t11", cwd: "/", labels: labels(place: "float", tab: missing, workspace: workspace)),
                LiveTerminal(address: "t12", cwd: "/", labels: labels(place: "down:t3", tab: missing)),
                LiveTerminal(
                    address: "t13", cwd: "/", labels: labels(place: "tab", tab: missing, workspace: workspace)),
            ], in: window)

        #expect(window.placed.map(\.address) == ["t13"], "a float or split made a tab under a key another Mac holds")
        #expect(window.placed.map(\.placement) == [.itsWorkspace])
    }

    @Test func aFloatOrSplitWhoseTabIsGone_opensATabInItsWorkspace_elseTheDocumentsFirstWorkspaceOpenHere() {
        let (gone, first, workspace, active, closed) = (UUID(), UUID(), UUID(), UUID(), UUID())
        let window = RecordingOrphanAdopter()
        window.workspaces = [first, workspace, active]

        place(
            [
                LiveTerminal(
                    address: "t9", cwd: "/", labels: labels(place: "float", tab: gone, workspace: workspace)),
                LiveTerminal(address: "t10", cwd: "/", labels: labels(place: "right:t3", tab: gone)),
                LiveTerminal(address: "t11", cwd: "/", labels: labels(place: "float", tab: gone, workspace: closed)),
            ], in: window,
            settledLayout: Self.layout([
                (closed, [UUID()]), (first, [UUID()]), (workspace, [UUID()]), (active, [UUID()]),
            ]),
            afterTheWait: true)

        #expect(
            window.placed.map(\.address) == ["t9", "t10", "t11"], "a float or split whose tab is gone was left unshown")
        #expect(window.placed.map(\.placement) == [.itsWorkspace, .itsWorkspace, .itsWorkspace])
        #expect(
            window.placed.map(\.workspace) == [workspace, first, first],
            "a Mac's focus or window order, or a workspace not open here, picked the workspace")
        let key = window.placed.first?.tab
        #expect(key != nil && key != gone, "the tab took the gone tab's key, so a late copy of it would merge over it")
        #expect(window.placed.map(\.tab) == [key, key, key], "two Macs, or two terminals, would key the tab apart")
    }

    @Test func anotherAppsPaneWhoseTabIsNotHereYet_waitsForIt_thenReopensItUnderANewKeyOnceItIsGone() {
        let (missing, workspace, active) = (UUID(), UUID(), UUID())
        let window = RecordingOrphanAdopter()
        window.workspaces = [active]
        let pane = LiveTerminal(
            address: "t9", cwd: "/",
            labels: ServerLabel.forPane(tab: missing, workspace: workspace).merging([
                ServerLabel.pane: "5258", ServerLabel.startedBy: "air-core",
            ]) { $1 })

        place([pane], in: window, core: "pro-core")

        #expect(window.placed.isEmpty, "another Mac's new tab was made here under its key, in this Mac's workspace")

        place(
            [pane], in: window, settledLayout: Self.layout([(active, [UUID()])]), afterTheWait: true, core: "pro-core")

        #expect(window.placed.map(\.placement) == [.itsWorkspace])
        #expect(window.placed.map(\.workspace) == [active])
        #expect(window.placed.first?.tab != missing, "the reopened tab took the key the other Mac's write holds")
    }

    @Test func anotherAppsPaneInAnAlreadyOpenTab_waitsForItsLayoutWrite_thenOpensAsATabIfStillUnshown() {
        let (existing, workspace) = (UUID(), UUID())
        let window = RecordingOrphanAdopter()
        window.tabs = [existing]
        window.workspaces = [workspace]
        let split = LiveTerminal(
            address: "t154", cwd: "/",
            labels: ServerLabel.forPane(tab: existing, workspace: workspace).merging([
                ServerLabel.pane: "5365", ServerLabel.startedBy: "air-core",
            ]) { $1 })

        place([split], in: window, settledLayout: Self.layout([(workspace, [existing])]), core: "work-core")

        #expect(
            window.placed.isEmpty,
            "another Mac's split in an already-open tab was adopted as a float before its layout write landed")

        place(
            [split], in: window, settledLayout: Self.layout([(workspace, [existing])]), afterTheWait: true,
            core: "work-core")

        #expect(window.placed.map(\.placement) == [.itsWorkspace])
        #expect(window.placed.map(\.workspace) == [workspace])
        #expect(window.placed.first?.tab != existing)
    }

    @Test func aParentlessLocalOrphanWhoseTabIsOpen_opensInItsWorkspace_withADistinctTabKey() {
        let (existing, workspace) = (UUID(), UUID())
        let window = RecordingOrphanAdopter()
        window.tabs = [existing]
        window.workspaces = [workspace]
        let first = LiveTerminal(
            address: "t9", cwd: "/",
            labels: ServerLabel.forPane(tab: existing, workspace: workspace).merging([
                ServerLabel.pane: "5258", ServerLabel.startedBy: "pro-core",
            ]) { $1 })
        let second = LiveTerminal(
            address: "t10", cwd: "/",
            labels: ServerLabel.forPane(tab: existing, workspace: workspace).merging([
                ServerLabel.pane: "5259", ServerLabel.startedBy: "pro-core",
            ]) { $1 })

        place([first], in: window, core: "pro-core")

        #expect(window.placed.map(\.placement) == [.itsWorkspace], "a parentless pane hid in an unreachable float")

        let orphans = LayoutRestore.orphans(among: [first, second], configuredFolders: [:])
        let keptKey = OrphanPlacement.tabKey(for: orphans[0], in: [])
        let firstKey = OrphanPlacement.tabKey(for: orphans[0], in: [existing])
        let secondKey = OrphanPlacement.tabKey(for: orphans[1], in: [existing])
        var remote = orphans[0]
        remote.machineID = "air-core"
        #expect(keptKey == existing)
        #expect(firstKey != existing)
        #expect(secondKey != existing && secondKey != firstKey)
        #expect(
            OrphanPlacement.tabKey(for: remote, in: [existing]) == existing,
            "another machine's terminal diverged from its zen.tab key")
    }

    @Test func anUnknownLocalCore_doesNotTreatAnAppPaneAsAnotherApps() {
        let (tab, workspace) = (UUID(), UUID())
        let window = RecordingOrphanAdopter()
        window.workspaces = [workspace]
        let pane = LiveTerminal(
            address: "t9", cwd: "/",
            labels: ServerLabel.forPane(tab: tab, workspace: workspace).merging([
                ServerLabel.pane: "5258", ServerLabel.startedBy: "pro-core",
            ]) { $1 })

        place([pane], in: window, core: nil)

        #expect(window.placed.map(\.placement) == [.itsWorkspace])
        #expect(window.placed.first?.tab == tab)
    }

    @Test func thisAppsOwnPaneWhoseTabIsNotHere_opensAtOnceUnderItsOwnKey() {
        let (missing, workspace) = (UUID(), UUID())
        let window = RecordingOrphanAdopter()
        window.workspaces = [workspace]

        place(
            [
                LiveTerminal(
                    address: "t9", cwd: "/",
                    labels: ServerLabel.forPane(tab: missing, workspace: workspace).merging([
                        ServerLabel.pane: "5258", ServerLabel.startedBy: "pro-core",
                    ]) { $1 })
            ], in: window, core: "pro-core")

        #expect(window.placed.map(\.placement) == [.itsWorkspace], "this app's pane waited on a write only it makes")
        #expect(window.placed.map(\.tab) == [missing])
    }

    @Test func aFloatWhoseTabIsGoneFromAnEmptyDocument_opensInRecovered() {
        let window = RecordingOrphanAdopter()
        window.holdsRecoveredWorkspace = true

        place(
            [LiveTerminal(address: "t9", cwd: "/", labels: labels(place: "float", tab: UUID()))], in: window,
            settledLayout: LayoutDocument(workspaces: []), afterTheWait: true)

        #expect(window.placed.map(\.placement) == [.recoveredWorkspace])
    }

    @Test func anotherMachinesTerminal_neverDecidesItsTabIsGone_butJoinsTheTabItsOwnMacReopened() {
        server.machinesChanged([ServerMachine(id: "air-core", name: "air", state: "connected")], at: 0)
        let (gone, other) = (UUID(), UUID())
        let window = RecordingOrphanAdopter()
        window.holdsRecoveredWorkspace = true
        let reopened = LayoutRestore.Orphan(
            terminal: LayoutDocument.Terminal(cwd: "/", terminal: "air/t9", pane: nil), workspace: nil, tab: gone,
            placement: .float, machineID: "air-core"
        ).reopeningItsGoneTab(into: nil).tab
        window.tabs = Set([reopened].compactMap { $0 })

        place(
            [
                LiveTerminal(address: "air/t9", cwd: "/", labels: labels(place: "float", tab: gone)),
                LiveTerminal(address: "air/t10", cwd: "/", labels: labels(place: "float", tab: other)),
            ], in: window, settledLayout: LayoutDocument(workspaces: []), afterTheWait: true)

        #expect(Set(window.placed.map(\.address)) == ["air/t9"], "this Mac decided another machine's tab was gone")
        #expect(window.placed.first?.placement == .itsTab)
        #expect(window.placed.first?.tab == reopened)
    }

    @Test func aFloatWhoseTabTheDocumentLacks_opensInThatTabOnceTheAppShowsIt_ratherThanReopeningIt() {
        let tab = UUID()
        let window = RecordingOrphanAdopter()
        let placer = placer(in: window) { _ in .settled(Self.layout([(UUID(), [UUID()])])) }
        let restore = LayoutRestore(
            document: LayoutDocument(workspaces: []),
            live: [LiveTerminal(address: "t9", cwd: "/", labels: labels(place: "float", tab: tab))], views: [],
            configs: [])

        placer.place(restore)
        clock.advance(by: LayoutRecorder.longestWait)
        window.tabs = [tab]
        placer.place(restore)

        #expect(window.placed.map(\.placement) == [.itsTab], "a tab not yet recorded read as gone and was reopened")
        #expect(window.placed.first?.tab == tab)
    }

    @Test func aTabIsGoneOnlyWhileNothingIsUnwritten_andOnceAnotherMacHasHadTimeToRecordIt() {
        let (gone, workspace) = (UUID(), UUID())
        let window = RecordingOrphanAdopter()
        window.workspaces = [workspace]
        var unwritten = true
        var passesAsked = 0
        let placer = placer(
            in: window, settling: { _ in unwritten ? .catchingUp : .settled(Self.layout([(workspace, [UUID()])])) },
            mayPlaceAppeared: {
                passesAsked += 1
                return false
            })
        let restore = LayoutRestore(
            document: LayoutDocument(workspaces: []),
            live: [LiveTerminal(address: "t9", cwd: "/", labels: labels(place: "float", tab: gone))], views: [],
            configs: [])

        placer.place(restore)
        clock.advance(by: LayoutRecorder.settleDelay)
        #expect(passesAsked == 1, "no pass ran once the unwritten change could have landed")
        clock.advance(by: LayoutRecorder.longestWait)
        placer.place(restore)
        #expect(window.placed.isEmpty, "a tab this Mac had not yet written read as gone")

        unwritten = false
        placer.place(restore)
        #expect(window.placed.map(\.placement) == [.itsWorkspace])
    }

    @Test func aTabIsGoneOnlyOnceAnotherMacHasHadTimeToRecordIt_andARecheckIsScheduledForThen() {
        let (gone, workspace) = (UUID(), UUID())
        let window = RecordingOrphanAdopter()
        window.workspaces = [workspace]
        var passesAsked = 0
        let placer = placer(
            in: window, settling: { _ in .settled(Self.layout([(workspace, [UUID()])])) },
            mayPlaceAppeared: {
                passesAsked += 1
                return false
            })
        let restore = LayoutRestore(
            document: LayoutDocument(workspaces: []),
            live: [LiveTerminal(address: "t9", cwd: "/", labels: labels(place: "float", tab: gone))], views: [],
            configs: [])

        placer.place(restore)
        clock.advance(by: LayoutRecorder.longestWait - 0.5)
        placer.place(restore)
        #expect(window.placed.isEmpty, "a tab another Mac had not yet recorded read as gone")
        #expect(passesAsked == 0)

        clock.advance(by: 0.5)
        #expect(passesAsked == 1, "no pass ran once the wait ran out, so the terminal stays unshown")
        placer.place(restore)
        #expect(window.placed.map(\.placement) == [.itsWorkspace])
    }

    @Test func aFailedTimedListing_isRetriedWithBackoff_untilAListingPlacesTheTerminal() async {
        let (gone, workspace) = (UUID(), UUID())
        let window = RecordingOrphanAdopter()
        window.workspaces = [workspace]
        let terminal = LiveTerminal(address: "t9", cwd: "/", labels: labels(place: "float", tab: gone))
        var listings = 0
        let placer = placer(
            in: window, settling: { _ in .settled(Self.layout([(workspace, [UUID()])])) }, mayPlaceAppeared: { true },
            list: { _ in
                listings += 1
                if listings == 1 { throw CancellationError() }
                return [terminal]
            })
        placer.place(LayoutRestore(document: LayoutDocument(workspaces: []), live: [terminal], views: [], configs: []))

        clock.advance(by: LayoutRecorder.longestWait)
        await waitUntil("the failed listing to finish", timeout: .seconds(5)) { !placer.isPlacing }
        #expect(listings == 1)
        #expect(window.placed.isEmpty)

        clock.advance(by: LayoutRecorder.settleDelay)
        await waitUntil("the retried listing to finish", timeout: .seconds(5)) { !placer.isPlacing }

        #expect(listings == 2, "a failed listing was never retried")
        #expect(window.placed.map(\.address) == ["t9"])
        #expect(!clock.hasPendingWork, "a placed terminal kept the placer listing")
    }

    @Test func aLayoutStillCatchingUp_isRecheckedWithBackoff_andARefusedTimerStaysArmed() async {
        let window = RecordingOrphanAdopter()
        var mayPlace = true
        var listings = 0
        let terminal = LiveTerminal(address: "t9", cwd: "/", labels: labels(place: "float", tab: UUID()))
        let placer = placer(
            in: window, settling: { _ in .catchingUp }, mayPlaceAppeared: { mayPlace },
            list: { _ in
                listings += 1
                return [terminal]
            })
        placer.place(LayoutRestore(document: LayoutDocument(workspaces: []), live: [terminal], views: [], configs: []))
        let pass = { (seconds: TimeInterval) in
            self.clock.advance(by: seconds)
            await waitUntil("the listing to finish", timeout: .seconds(5)) { !placer.isPlacing }
        }

        await pass(LayoutRecorder.settleDelay)
        await pass(LayoutRecorder.settleDelay)
        #expect(listings == 1, "a layout still catching up was listed for every second")
        await pass(LayoutRecorder.settleDelay)
        #expect(listings == 2)

        mayPlace = false
        await pass(4 * LayoutRecorder.settleDelay)
        #expect(clock.hasPendingWork, "a recheck that fell due while placing was refused was dropped")
        mayPlace = true
        await pass(8 * LayoutRecorder.settleDelay)
        #expect(listings == 3)
    }

    @Test func aLayoutThisVersionCannotRead_waitsForAChangeWithoutPolling_whileOneCatchingUpRechecks() {
        let window = RecordingOrphanAdopter()
        var settling = LayoutSync.Settling.unknown
        let placer = placer(in: window, settling: { _ in settling })
        let restore = LayoutRestore(
            document: LayoutDocument(workspaces: []),
            live: [LiveTerminal(address: "t9", cwd: "/", labels: labels(place: "float", tab: UUID()))], views: [],
            configs: [])

        placer.place(restore)
        #expect(!clock.hasPendingWork, "a document this version cannot read kept the placer listing")

        settling = .catchingUp
        placer.place(restore)
        #expect(clock.hasPendingWork)
    }

    @Test func aFailedListing_keepsHowLongATerminalHasWaitedOnItsGoneTab() async {
        let (gone, workspace) = (UUID(), UUID())
        let window = RecordingOrphanAdopter()
        window.workspaces = [workspace]
        let placer = placer(
            in: window, settling: { _ in .settled(Self.layout([(workspace, [UUID()])])) }, mayPlaceAppeared: { true })
        let restore = LayoutRestore(
            document: LayoutDocument(workspaces: []),
            live: [LiveTerminal(address: "t9", cwd: "/", labels: labels(place: "float", tab: gone))], views: [],
            configs: [])

        placer.place(restore)
        clock.advance(by: LayoutRecorder.longestWait - 1)
        placer.placeAppeared()
        await waitUntil("the failed listing to finish", timeout: .seconds(5)) { !placer.isPlacing }
        clock.advance(by: 1)
        placer.place(restore)

        #expect(window.placed.map(\.address) == ["t9"], "a failed listing restarted the wait")
    }

    @Test func aReopenedTabsKeyIsTheSameOnEveryMac_andNeverLeadsBackToTheGoneKey() {
        let gone = UUID()
        func orphan(tab: UUID?) -> LayoutRestore.Orphan {
            LayoutRestore.Orphan(
                terminal: LayoutDocument.Terminal(cwd: "/", terminal: "t9", pane: nil), workspace: nil, tab: tab,
                placement: .float, machineID: nil)
        }
        let reopened = orphan(tab: gone).reopeningItsGoneTab(into: nil).tab

        #expect(reopened == orphan(tab: gone).reopeningItsGoneTab(into: nil).tab)
        #expect(reopened != gone)
        #expect(
            orphan(tab: reopened).reopeningItsGoneTab(into: nil).tab != gone,
            "reopening a reopened tab gave the gone key")
    }

    @Test func aWorkspacePlacement_neverTakesTheConfiguredWorkspaceHoldingItsFolder() throws {
        let configured = UUID()
        let found = LayoutRestore.orphans(
            among: [
                LiveTerminal(address: "t9", cwd: "/repo/app", labels: [ServerLabel.place: "workspace"]),
                LiveTerminal(address: "t10", cwd: "/repo/app", labels: [:]),
            ], configuredFolders: [configured: URL(fileURLWithPath: "/repo")])

        #expect(found.map(\.workspace) == [nil, configured], "zen's new workspace joined a configured one")
    }

    @Test func anOrphansTabOpensInAWorkspaceOfItsOwnMachine_theActiveOneWhenItIsThere_elseTheFirst() {
        func workspace(_ raw: Int, on machine: String?) -> WorkspaceController {
            WorkspaceController(
                id: WorkspaceID(raw: raw), isConfigured: false, name: nil, folder: URL(fileURLWithPath: "/"),
                firstTab: TabID(raw), machineID: machine)
        }
        let (mac, air, airActive) = (workspace(1, on: nil), workspace(2, on: "air-core"), workspace(3, on: "air-core"))
        let all = [mac, air, airActive]
        func orphan(on machine: String?, workspace: UUID? = nil) -> LayoutRestore.Orphan {
            LayoutRestore.Orphan(
                terminal: LayoutDocument.Terminal(cwd: "/", terminal: "t9", pane: nil), workspace: workspace,
                tab: UUID(), placement: .tab, machineID: machine)
        }

        let fromAir = OrphanPlacement.activeWorkspace.workspace(for: orphan(on: "air-core"), among: all, active: mac)
        #expect(fromAir === air, "another machine's terminal went into this Mac's active workspace")
        #expect(
            OrphanPlacement.activeWorkspace.workspace(for: orphan(on: "air-core"), among: all, active: airActive)
                === airActive)
        #expect(OrphanPlacement.activeWorkspace.workspace(for: orphan(on: nil), among: all, active: airActive) === mac)
        #expect(
            OrphanPlacement.itsWorkspace.workspace(for: orphan(on: nil, workspace: air.key), among: all, active: mac)
                == nil, "a key of another machine's workspace took this Mac's terminal")
    }

    @Test func aFloatJoinsItsTabOnAnyMachine_whileEveryOtherPlacementKeepsToItsOwnMachinesWorkspaces() {
        let (mac, air) = (
            WorkspaceController(
                id: WorkspaceID(raw: 1), isConfigured: false, name: nil, folder: URL(fileURLWithPath: "/"),
                firstTab: TabID(1), machineID: nil),
            WorkspaceController(
                id: WorkspaceID(raw: 2), isConfigured: false, name: nil, folder: URL(fileURLWithPath: "/"),
                firstTab: TabID(2), machineID: "air-core")
        )
        func orphan(_ placement: PanePlacement) -> LayoutRestore.Orphan {
            LayoutRestore.Orphan(
                terminal: LayoutDocument.Terminal(cwd: "/", terminal: "t9", pane: nil), workspace: nil, tab: UUID(),
                placement: placement, machineID: nil)
        }

        #expect(
            OrphanPlacement.itsTab.admits(air, for: orphan(.float)), "a helper here never opened under its parent there"
        )
        #expect(OrphanPlacement.itsTab.admits(mac, for: orphan(.float)))
        #expect(!OrphanPlacement.itsTab.admits(air, for: orphan(.tab)))
        #expect(!OrphanPlacement.besidePane.admits(air, for: orphan(.beside("t3", .right))))
        #expect(!OrphanPlacement.itsWorkspace.admits(air, for: orphan(.float)))
    }

    @Test func aHelpersTabIsGone_onlyWhenTheDocumentHoldingItsParentsWorkspaceLacksIt_whileAnyOtherOrphanReadsThisMacs()
    {
        let (tab, workspace) = (UUID(), UUID())
        let empty = LayoutDocument(workspaces: [])
        let holdingWorkspace = Self.layout([(workspace, [UUID()])])
        let holdingTab = Self.layout([(workspace, [tab])])
        func helper(_ elsewhere: [LayoutSync.Settling]) -> OrphanPlacer.TabFate {
            OrphanPlacer.fate(ofTab: tab, in: workspace, here: empty, elsewhere: elsewhere, parentElsewhere: true)
        }

        #expect(helper([.settled(holdingTab), .unknown]) == .held, "a parent's tab on another machine read as gone")
        #expect(helper([.settled(holdingWorkspace), .catchingUp]) == .gone)
        #expect(helper([.unknown]) == .unknown, "a tab on a machine not read yet read as gone")
        #expect(helper([]) == .unknown, "a parent's tab on a machine this one has not added read as gone")
        #expect(helper([.catchingUp]) == .catchingUp)
        #expect(
            OrphanPlacer.fate(ofTab: tab, in: workspace, here: empty, elsewhere: [], parentElsewhere: false) == .gone,
            "an orphan whose parent is here waited on other machines' documents")
    }

    @Test func aWorkspacePlacement_opensANewWorkspaceAtItsFolder_namedByItsTitle_andJoinsItOnceItIsOpen() throws {
        server.machinesChanged([ServerMachine(id: "air-core", name: "air", state: "connected")], at: 0)
        let (fresh, open, tab) = (UUID(), UUID(), UUID())
        let window = RecordingOrphanAdopter()
        window.workspaces = [open]
        var titled = labels(place: "workspace", tab: tab, workspace: fresh)
        titled[ServerLabel.title] = "Review"

        place(
            [
                LiveTerminal(address: "t9", cwd: "/repo/app", labels: titled),
                LiveTerminal(
                    address: "t10", cwd: "/", labels: labels(place: "workspace", tab: UUID(), workspace: open)),
                LiveTerminal(address: "air/t11", cwd: "/air", labels: labels(place: "workspace", tab: UUID())),
                LiveTerminal(
                    address: "air/t12", cwd: "/air", labels: labels(place: "workspace", tab: UUID(), workspace: fresh)),
            ], in: window)

        #expect(
            window.placed.map(\.address) == ["t9", "t10", "air/t12"], "each Mac would key the workspace its own way")
        #expect(window.placed.map(\.placement) == [.newWorkspace, .itsWorkspace, .newWorkspace])
        #expect(window.placed.first?.tab == tab)
        #expect(window.placed.last?.machineID == "air-core")
        let orphan = try #require(
            LayoutRestore.orphans(
                among: [LiveTerminal(address: "t9", cwd: "/repo/app", labels: titled)], configuredFolders: [:]
            ).first)
        let made = try #require(OrphanPlacement.newWorkspace.madeWorkspace(for: orphan, inWindowHolding: []))
        #expect(made.name == "Review")
        #expect(made.folder.path == "/repo/app")
        #expect(made.key == fresh)
    }

    private func placeNewWorkspace(
        openedFrom asking: UUID?, in windows: (key: RecordingOrphanAdopter, behind: RecordingOrphanAdopter),
        byListing: Bool
    ) async {
        var asked = labels(place: "workspace", tab: UUID(), workspace: UUID())
        asked["zen.opened-from"] = asking?.uuidString
        let live = [LiveTerminal(address: "t9", cwd: "/repo", labels: asked)]
        let placer = placer(in: windows.key, windows.behind, mayPlaceAppeared: { true }, list: { _ in live })
        if byListing {
            placer.place(
                LayoutRestore(document: LayoutDocument(workspaces: []), live: live, views: [], configs: []))
        } else {
            await withCheckedContinuation { placed in placer.place("t9") { placed.resume() } }
        }
    }

    @Test(arguments: [true, false])
    func aNewWorkspace_opensInTheWindowThatAskedForIt_whicheverPassPlacesIt(byListing: Bool) async {
        let asking = UUID()
        let (key, behind) = (RecordingOrphanAdopter(), RecordingOrphanAdopter())
        behind.workspaces = [asking]

        await placeNewWorkspace(openedFrom: asking, in: (key, behind), byListing: byListing)

        #expect(behind.placed.map(\.address) == ["t9"])
        #expect(key.placed.isEmpty, "the key window took a workspace another window asked for")
    }

    @Test(arguments: [nil, UUID()], [true, false])
    func aNewWorkspaceNoOpenWindowAskedFor_opensInTheKeyWindow(asking: UUID?, byListing: Bool) async {
        let (key, behind) = (RecordingOrphanAdopter(), RecordingOrphanAdopter())
        behind.workspaces = [UUID()]

        await placeNewWorkspace(openedFrom: asking, in: (key, behind), byListing: byListing)

        #expect(key.placed.map(\.address) == ["t9"])
        #expect(behind.placed.isEmpty)
    }

    @Test func aTabListedBeforeTheNewWorkspaceItsKeyNames_joinsThatWorkspace() {
        let made = UUID()
        let window = RecordingOrphanAdopter()

        place(
            [
                LiveTerminal(address: "t10", cwd: "/", labels: labels(place: "tab", tab: UUID(), workspace: made)),
                LiveTerminal(
                    address: "t9", cwd: "/repo", labels: labels(place: "workspace", tab: UUID(), workspace: made)),
            ], in: window)

        #expect(window.placed.map(\.address) == ["t9", "t10"])
        #expect(window.placed.map(\.placement) == [.newWorkspace, .itsWorkspace])
    }

    @Test func aTabPlacement_opensANewTabInItsWorkspace_andJoinsAnOpenTabOnlyWhenParented() {
        let (open, fresh, workspace) = (UUID(), UUID(), UUID())
        let window = RecordingOrphanAdopter()
        window.tabs = [open]
        window.workspaces = [workspace]
        var parented = labels(place: "tab", tab: open, workspace: workspace)
        parented[ServerLabel.parent] = "t1"

        place(
            [
                LiveTerminal(address: "t9", cwd: "/", labels: labels(place: "tab", tab: fresh, workspace: workspace)),
                LiveTerminal(address: "t10", cwd: "/", labels: parented),
                LiveTerminal(address: "t11", cwd: "/", labels: labels(place: "tab", tab: open, workspace: workspace)),
            ], in: window)

        #expect(window.placed.map(\.placement) == [.itsWorkspace, .itsTab, .itsWorkspace])
    }

    @Test func anotherMachinesTerminal_opensANewTabOnlyWithTheKeyItsZenTabLabelGives() {
        server.machinesChanged([ServerMachine(id: "air-core", name: "air", state: "connected")], at: 0)
        let workspace = UUID()
        let window = RecordingOrphanAdopter()
        window.workspaces = [workspace]

        place(
            [
                LiveTerminal(address: "air/t9", cwd: "/", labels: labels(place: "tab", workspace: workspace)),
                LiveTerminal(
                    address: "air/t10", cwd: "/", labels: labels(place: "tab", tab: UUID(), workspace: workspace)),
            ], in: window)

        #expect(window.placed.map(\.address) == ["air/t10"], "each Mac would key the unlabeled tab its own way")
    }

    @Test func anotherMachinesTerminal_isPlacedOnItsMachine_onlyWhenItAsksForAPlace_whatever_itsTokenIsHere() {
        server.machinesChanged([ServerMachine(id: "air-core", name: "air", state: "connected")], at: 0)
        let tab = UUID()
        let window = RecordingOrphanAdopter()
        window.tabs = [tab]
        window.holdsRecoveredWorkspace = true
        let token = NavRegistry.shared.mintToken()
        NavRegistry.shared.register(token: token) { _ in }
        defer { NavRegistry.shared.unregister(token: token) }
        var asking = labels(place: "float", tab: tab)
        asking[ServerLabel.pane] = String(token)

        place(
            [
                LiveTerminal(address: "air/t9", cwd: "/", labels: asking),
                LiveTerminal(address: "air/t10", cwd: "/", labels: ServerLabel.forPane(tab: tab, workspace: nil)),
                LiveTerminal(address: "pro/t11", cwd: "/", labels: labels(place: "float", tab: tab)),
            ], in: window)

        #expect(window.placed.map(\.address) == ["air/t9"], "another Mac's pane or an unknown machine's was taken")
        #expect(window.placed.first?.machineID == "air-core")
        #expect(window.placed.first?.placement == .itsTab)
    }
}
