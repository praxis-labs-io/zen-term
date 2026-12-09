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
            firstTab: TabID(1), machine: machine)
    }

    @Test func anOfflineMachinesWorkspace_isRefused_withAToastNamingTheMachine() {
        for state in [TerminalKit.Machine.State.unreachable, .needsLogin, .needsUpdate] {
            machines = [TerminalKit.Machine(id: "id-air", name: "air", state: state)]
            shown = []
            gate = OfflineMachineGate(
                machines: { [unowned self] in machines }, show: { [unowned self] in shown.append($0) })

            #expect(gate.refuses(Self.workspace(on: "air")))
            #expect(shown.map(\.title) == ["air Is Not Connected"])
        }
    }

    @Test func thisMacs_aConnectedMachines_andAConnectingMachinesWorkspaces_change() {
        machines = [
            TerminalKit.Machine(id: "1", name: "air", state: .connected),
            TerminalKit.Machine(id: "2", name: "pro", state: .connecting),
        ]

        #expect(!gate.refuses(Self.workspace(on: nil)))
        #expect(!gate.refuses(Self.workspace(on: "air")))
        #expect(!gate.refuses(Self.workspace(on: "pro")))
        #expect(!gate.refuses(nil))
        #expect(shown.isEmpty)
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

        #expect(gate.refuses(Self.workspace(on: "air")))
        #expect(gate.refuses(Self.workspace(on: "air")))
        #expect(shown.count == 1)
    }

    @Test func aConfirmedClose_changesNothing_whenTheMachineWentOfflineWhileTheConfirmWasOpen() {
        machines = [TerminalKit.Machine(id: "id-air", name: "air", state: .connected)]
        let workspace = Self.workspace(on: "air")
        var closed = 0
        let close = gate.rechecking(workspace) { closed += 1 }

        machines = [TerminalKit.Machine(id: "id-air", name: "air", state: .unreachable)]
        close()
        #expect(closed == 0)
        #expect(shown.map(\.title) == ["air Is Not Connected"])

        machines = [TerminalKit.Machine(id: "id-air", name: "air", state: .connected)]
        close()
        #expect(closed == 1)
    }

    @Test func theToastsMessage_fitsTheToastLineByLine_forALongMachineName() throws {
        let message = try #require(OfflineMachineGate.toast("omakase-work").message)

        for line in message.split(separator: "\n") {
            let width = (String(line) as NSString).size(withAttributes: [.font: ToastView.messageFont]).width
            #expect(width <= ToastView.messageMaxWidth, "wraps: \(line)")
        }
    }
}
