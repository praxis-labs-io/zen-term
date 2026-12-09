import ControlProtocol
import Testing
import ZenTermTestSupport

@testable import ZenTerm

// What the control socket answers for an `ssh:` address that names no open host workspace.
@Suite(.leakChecked, .serialized)
@MainActor
final class ControlSSHAddressTests {
    private let originalConfig = GeneralConfig.current
    private var raised = 0
    private var configReads = 0

    init() {
        var config = GeneralConfig.builtIn
        config.sshHosts = [SSHHostEntry(alias: "devbox")]
        GeneralConfig.setCurrentForTesting(config)
    }

    isolated deinit {
        GeneralConfig.setCurrentForTesting(originalConfig)
    }

    private struct AnsweredOK: Error {}

    private func respond(_ cmd: ControlCommand, _ args: ControlArgs) throws -> ControlError {
        var responder = ControlResponder(windows: { [] }, keyWindow: { nil })
        responder.bringForward = { [unowned self] _ in raised += 1 }
        responder.loadWorkspaces = { [unowned self] completion in
            configReads += 1
            completion([])
        }
        var reply: ControlReply?
        responder.respond(to: ControlRequest(id: 1, cmd: cmd, args: args)) { reply = $0 }
        guard case .failure(let error) = try #require(reply, "\(cmd.rawValue) never answered") else {
            Issue.record("\(cmd.rawValue) succeeded: \(String(describing: reply))")
            throw AnsweredOK()
        }
        return error
    }

    @Test func aHostNotInSettingsIsNotFound_inEveryWorkspaceCommand() throws {
        for cmd in [ControlCommand.workspaceOpen, .workspaceSwitch, .workspaceClose, .tabNew] {
            let refusal = try respond(cmd, ControlArgs(workspace: "ssh:nope", focus: true))
            #expect(refusal.code == .notFound, "\(cmd.rawValue)")
            #expect(refusal.message == "There is no remote host nope in Settings.", "\(cmd.rawValue)")
        }
        #expect(raised == 0)
    }

    @Test func aHostWithNoSession_isNotFound_forCommandsThatNeedItsWorkspace() throws {
        for cmd in [ControlCommand.workspaceSwitch, .workspaceClose, .tabNew] {
            let refusal = try respond(cmd, ControlArgs(workspace: "ssh:devbox"))
            #expect(refusal.code == .notFound, "\(cmd.rawValue)")
            #expect(
                refusal.message
                    == "ssh:devbox is not connected. workspace.open ssh:devbox --focus shows its Connect screen.",
                "\(cmd.rawValue)")
        }
    }

    @Test func workspaceOpenOfAnUnconnectedHost_withoutFocus_refusesAndRaisesNothing() throws {
        let refusal = try respond(.workspaceOpen, ControlArgs(workspace: "ssh:devbox"))

        #expect(refusal.code == .refused)
        #expect(refusal.message == "ssh:devbox is not connected. Add --focus to show its Connect screen.")
        #expect(raised == 0)
        #expect(configReads == 0)
    }

    @Test func workspaceOpenOfAHostNotInSettingsIsNotFoundWithoutReadingTheConfig() throws {
        var config = GeneralConfig.builtIn
        config.sshHosts = []
        GeneralConfig.setCurrentForTesting(config)

        #expect(try respond(.workspaceOpen, ControlArgs(workspace: "ssh:devbox")).code == .notFound)
        #expect(configReads == 0, "a host address never names a configured workspace")
        #expect(try respond(.workspaceOpen, ControlArgs(workspace: "nowhere")).code == .notFound)
        #expect(configReads == 1)
    }

    @Test func aWorktreeCommandAddressedToAHostNotInSettings_isNotFound() throws {
        let missing = try respond(.worktreeList, ControlArgs(workspace: "ssh:nowhere"))

        #expect(missing.code == .notFound)
        #expect(missing.message == "There is no remote host nowhere in Settings.")
    }

    @Test func anUnknownAskpassTokenIsNotFound() throws {
        let refused = try respond(.sshAskpass, ControlArgs(token: "guess", prompt: "Password: ", sshPID: 1))

        #expect(refused.code == .notFound)
        #expect(refused.message == "No ssh login is waiting for an answer.")
    }
}
