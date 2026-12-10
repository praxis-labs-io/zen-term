import ControlProtocol
import Foundation
import LayoutKit
import PaneKit
import ServerKit
import Testing
import ZenTermTestSupport

@testable import TerminalKit
@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct OrphanPlacementTests {
    private let server = TerminalServer(executable: URL(fileURLWithPath: "/nonexistent/zenterm-server"), session: nil)

    private func place(_ live: [LiveTerminal], in window: RecordingOrphanAdopter, isOnlyInstance: Bool = true) {
        let placer = OrphanPlacer(
            server: { [server] in server }, adopters: { [window] }, isOnlyInstance: { isOnlyInstance },
            mayPlaceAppeared: { true })
        placer.place(LayoutRestore(document: LayoutDocument(workspaces: []), live: live, views: [], configs: []))
    }

    private func labels(place: String, tab: UUID? = nil, workspace: UUID? = nil) -> [String: String] {
        ServerLabel.forPane(tab: tab, workspace: workspace).merging([ServerLabel.place: place]) { $1 }
    }

    @Test func aPlaceLabelReadsAsAFloatATabOrASplitBesideAnAddress() {
        #expect(PanePlacement(label: "float") == .float)
        #expect(PanePlacement(label: "tab") == .tab)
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
