import ControlProtocol
import Foundation
import PaneKit
import ServerKit
import TabKit
import Testing
import ZenTermTestSupport

@testable import TerminalKit
@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct OrphanPlacementTests {
    private let server = TerminalServer(executable: URL(fileURLWithPath: "/nonexistent/zenterm-server"), session: nil)

    private func place(
        _ live: [LiveTerminal], in window: RecordingOrphanAdopter, isOnlyInstance: Bool = true,
        loadedTabs: [String?: Set<UUID>] = [:]
    ) {
        let placer = OrphanPlacer(
            server: { [server] in server }, adopters: { [window] }, isOnlyInstance: { isOnlyInstance },
            mayPlaceAppeared: { true }, loadedTabs: { loadedTabs[$0] })
        placer.place(LayoutRestore(document: LayoutDocument(workspaces: []), live: live, views: [], configs: []))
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

    @Test func aSplitPlacement_opensBesideItsPane_andAsAFloatInItsTabWhenNoWindowShowsThatPane() {
        let tab = UUID()
        let window = RecordingOrphanAdopter()
        window.tabs = [tab]
        window.splittableAddresses = ["t3"]

        place(
            [
                LiveTerminal(address: "t9", cwd: "/", labels: labels(place: "right:t3", tab: tab)),
                LiveTerminal(address: "t10", cwd: "/", labels: labels(place: "down:t4", tab: tab)),
            ], in: window)

        #expect(window.placed.map(\.address) == ["t9", "t10"])
        #expect(window.placed.map(\.placement) == [.besidePane, .itsTab])
        #expect(window.placed.first?.beside == "t3")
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

    @Test func aFloatOrSplitWhoseTabIsGoneFromItsLoadedDocument_opensATabInItsWorkspace_elseTheActiveOne() {
        let (gone, workspace) = (UUID(), UUID())
        let window = RecordingOrphanAdopter()
        window.workspaces = [workspace]

        place(
            [
                LiveTerminal(
                    address: "t9", cwd: "/", labels: labels(place: "float", tab: gone, workspace: workspace)),
                LiveTerminal(address: "t10", cwd: "/", labels: labels(place: "right:t3", tab: gone)),
            ], in: window, loadedTabs: [nil: [UUID()]])

        #expect(window.placed.map(\.address) == ["t9", "t10"], "a float or split whose tab is gone was left unshown")
        #expect(window.placed.map(\.placement) == [.itsWorkspace, .activeWorkspace])
        let key = window.placed.first?.tab
        #expect(key != nil && key != gone, "the tab took the gone tab's key, so a late copy of it would merge over it")
        #expect(window.placed.map(\.tab) == [key, key], "two Macs, or two terminals, would key the tab apart")
    }

    @Test func aFloatWhoseTabIsGone_staysOnItsMachine_andOneWhoseTabTheDocumentHolds_waits() {
        server.machinesChanged([ServerMachine(id: "air-core", name: "air", state: "connected")], at: 0)
        let (gone, held, workspace) = (UUID(), UUID(), UUID())
        let window = RecordingOrphanAdopter()
        window.holdsRecoveredWorkspace = true

        place(
            [
                LiveTerminal(address: "air/t9", cwd: "/", labels: labels(place: "float", tab: gone)),
                LiveTerminal(
                    address: "air/t10", cwd: "/", labels: labels(place: "float", tab: held, workspace: workspace)),
                LiveTerminal(address: "t11", cwd: "/", labels: labels(place: "down:t3", tab: gone)),
            ], in: window, loadedTabs: ["air-core": [held]])

        #expect(
            window.placed.map(\.address) == ["air/t9"], "a tab the loaded document holds, or one not loaded, opened")
        #expect(window.placed.first?.placement == .activeWorkspace)
        #expect(window.placed.first?.machineID == "air-core")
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
        let made = try #require(OrphanPlacement.newWorkspace.madeWorkspace(for: orphan))
        #expect(made.name == "Review")
        #expect(made.folder.path == "/repo/app")
        #expect(made.key == fresh)
    }

    @Test func aTabPlacement_opensANewTabInItsWorkspace_andJoinsTheTabItsKeyNamesWhenThatOneIsOpen() {
        let (open, fresh, workspace) = (UUID(), UUID(), UUID())
        let window = RecordingOrphanAdopter()
        window.tabs = [open]
        window.workspaces = [workspace]

        place(
            [
                LiveTerminal(address: "t9", cwd: "/", labels: labels(place: "tab", tab: fresh, workspace: workspace)),
                LiveTerminal(address: "t10", cwd: "/", labels: labels(place: "tab", tab: open, workspace: workspace)),
            ], in: window)

        #expect(window.placed.map(\.placement) == [.itsWorkspace, .itsTab])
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
