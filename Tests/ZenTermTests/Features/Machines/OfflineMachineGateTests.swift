import AppKit
import TabKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
final class OfflineMachineGateTests {
    private var machines: [TerminalKit.Machine] = []
    private var shown: [ToastContent] = []
    private lazy var gate = OfflineMachineGate(
        machines: { [unowned self] in self.machines }, show: { [unowned self] in self.shown.append($0) })

    private static func workspace(on machine: String?) -> WorkspaceController {
        WorkspaceController(
            id: WorkspaceID(raw: 1), isConfigured: true, name: "repo", folder: URL(fileURLWithPath: "/tmp/zen-1"),
            firstTab: TabID(1), machineID: machine.map { "id-\($0)" })
    }

    @Test func anOfflineMachinesWorkspace_isRefused_withAToastNamingTheMachine() {
        for state in [TerminalKit.Machine.State.unreachable, .needsLogin, .needsUpdate] {
            machines = [TerminalKit.Machine(id: "id-air", name: "air", state: state)]
            shown = []
            gate = OfflineMachineGate(
                machines: { [unowned self] in machines }, show: { [unowned self] in shown.append($0) })

            #expect(gate.refuses(Self.workspace(on: "air"), .split))
            #expect(shown.map(\.title) == ["Can't Split"])
            #expect(shown.first?.message?.hasPrefix("air is not\nconnected") == true)
        }
    }

    @Test func thisMacs_aConnectedMachines_andAConnectingMachinesWorkspaces_change() {
        machines = [
            TerminalKit.Machine(id: "id-air", name: "air", state: .connected),
            TerminalKit.Machine(id: "id-pro", name: "pro", state: .connecting),
        ]

        #expect(!gate.refuses(Self.workspace(on: nil), .split))
        #expect(!gate.refuses(Self.workspace(on: "air"), .split))
        #expect(!gate.refuses(Self.workspace(on: "pro"), .split))
        #expect(!gate.refuses(nil, .split))
        #expect(shown.isEmpty)
    }

    @Test func aRenamedMachinesWorkspace_isRefusedWhileOffline_andItsAgentRowsDim_withAToastNamingItsNewName() {
        machines = [TerminalKit.Machine(id: "id-air", name: "laptop", state: .unreachable)]

        #expect(gate.offlineState(Self.workspace(on: "air")) == .unreachable, "the state an agent row dims for")
        #expect(gate.refuses(Self.workspace(on: "air"), .split))
        #expect(shown.first?.message?.hasPrefix("laptop is not\nconnected") == true)
    }

    @Test func anOfflineMachinesWorkspace_readsItsState_withNoToast_untilItsMachineConnects() {
        machines = [TerminalKit.Machine(id: "id-air", name: "air", state: .needsLogin)]

        #expect(gate.offlineState(Self.workspace(on: "air")) == .needsLogin)
        #expect(gate.offlineState(Self.workspace(on: nil)) == nil)
        #expect(shown.isEmpty)

        machines = [TerminalKit.Machine(id: "id-air", name: "air", state: .connected)]
        #expect(gate.offlineState(Self.workspace(on: "air")) == nil)
    }

    @Test func aRepeatedRefusal_showsOneToast_andStillRefuses() {
        machines = [TerminalKit.Machine(id: "id-air", name: "air", state: .unreachable)]

        #expect(gate.refuses(Self.workspace(on: "air"), .split))
        #expect(gate.refuses(Self.workspace(on: "air"), .split))
        #expect(shown.count == 1)
    }

    @Test func alternatingTwoRefusedActions_showsEachToastOnce_untilItsThrottleEnds() {
        machines = [TerminalKit.Machine(id: "id-air", name: "air", state: .unreachable)]
        let start = Date()
        let air = Self.workspace(on: "air")

        for second in 0..<3 {
            let now = start.addingTimeInterval(TimeInterval(second))
            #expect(gate.refuses(air, .split, at: now))
            #expect(gate.refuses(air, .openTab, at: now))
        }
        #expect(shown.map(\.title) == ["Can't Split", "Can't Open a Tab"])

        #expect(gate.refuses(air, .split, at: start.addingTimeInterval(ToastThrottle<Bool>.interval)))
        #expect(shown.map(\.title) == ["Can't Split", "Can't Open a Tab", "Can't Split"])
    }

    @Test func eachRefusedAction_isNamedInTheToastsTitle() {
        machines = [TerminalKit.Machine(id: "id-air", name: "air", state: .unreachable)]

        for action in OfflineMachineGate.Action.allCases {
            #expect(gate.refuses(Self.workspace(on: "air"), action))
        }

        #expect(
            shown.map(\.title) == [
                "Can't Split", "Can't Open a Tab", "Can't Rename", "Can't Move", "Can't Close", "Can't Open a Drawer",
                "Can't Close Float", "Can't Close Agent",
            ])
    }

    @Test func everyRefusedActionsTitle_fitsTheToastsTitleColumn() {
        for action in OfflineMachineGate.Action.allCases {
            let title = OfflineMachineGate.toast("omakase-work", refusing: action).title
            let width = (title as NSString).size(withAttributes: [.font: ToastView.titleFont]).width
            #expect(width <= ToastView.titleMaxWidth, "truncates: \(title)")
        }
    }

    @Test func closingAFloatsPane_isCloseFloat_andAnyOtherPane_isClose() {
        let surface = RecordingSurface()
        let pane = { (location: PaneHandle.Location) in
            PaneHandle(token: 1, content: .terminal(surface), location: location, surfaceID: SurfaceID(raw: 1))
        }

        #expect(OfflineMachineGate.Action.closing(pane(.float)) == .closeFloat)
        #expect(OfflineMachineGate.Action.closing(pane(.tree)) == .close)
        #expect(OfflineMachineGate.Action.closing(pane(.drawer(.bottom))) == .close)
        #expect(OfflineMachineGate.Action.closing(nil) == .close)
    }

    @Test func aConfirmedClose_changesNothing_whenTheMachineWentOfflineWhileTheConfirmWasOpen() {
        machines = [TerminalKit.Machine(id: "id-air", name: "air", state: .connected)]
        let workspace = Self.workspace(on: "air")
        var closed = 0
        let close = gate.rechecking(workspace, .close) { closed += 1 }

        machines = [TerminalKit.Machine(id: "id-air", name: "air", state: .unreachable)]
        close()
        #expect(closed == 0)
        #expect(shown.map(\.title) == ["Can't Close"])

        machines = [TerminalKit.Machine(id: "id-air", name: "air", state: .connected)]
        close()
        #expect(closed == 1)
    }

    @Test func theToastsMessage_fitsTheToastLineByLine_forALongMachineName() throws {
        let message = try #require(OfflineMachineGate.toast("omakase-work", refusing: .split).message)

        for line in message.split(separator: "\n") {
            let width = (String(line) as NSString).size(withAttributes: [.font: ToastView.messageFont]).width
            #expect(width <= ToastView.messageMaxWidth, "wraps: \(line)")
        }
    }
}
