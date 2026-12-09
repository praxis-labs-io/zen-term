import ControlProtocol
import Foundation
import TerminalKit

// The machine logins under way, each asking ssh's questions through `zen` as askpass with a token of its own.
@MainActor
final class MachineLogins {
    private let after: MachineAskpass.After
    private var askpasses: [MachineAskpass] = []

    init(after: MachineAskpass.After? = nil) {
        self.after =
            after ?? { delay, work in
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated(work) }
            }
    }

    func begin() -> MachineAskpass {
        let askpass = MachineAskpass(after: after)
        askpasses.append(askpass)
        return askpass
    }

    func end(_ askpass: MachineAskpass) {
        askpass.end()
        askpasses.removeAll { $0 === askpass }
    }

    func ask(
        _ prompt: String, sshPID: Int?, token: String, hangup: ControlHangup, reply: @escaping MachineAskpass.Reply
    ) -> Bool {
        guard let askpass = askpasses.first(where: { $0.accepts(token) }) else { return false }
        askpass.ask(prompt, sshPID: sshPID, hangup: hangup, reply: reply)
        return true
    }

    // The token, never `caller.pane`, picks the login: any process of this user can claim a pane. A machine login
    // answers first, then a host connection in any window.
    func answer(
        _ request: ControlRequest, windows: [WindowController], hangup: ControlHangup,
        reply: @escaping (ControlReply) -> Void
    ) {
        guard let token = request.args.token, let prompt = request.args.prompt else {
            return reply(.failure(ControlError(.badRequest, "ssh.askpass needs a token and a prompt.")))
        }
        let answer: MachineAskpass.Reply = { reply($0.map { AskpassResult(answer: $0) }) }
        let sshPID = request.args.sshPID
        let asked =
            ask(prompt, sshPID: sshPID, token: token, hangup: hangup, reply: answer)
            || windows.contains { $0.askLogin(prompt, sshPID: sshPID, token: token, hangup: hangup, reply: answer) }
        if !asked { reply(.failure(ControlError(.notFound, "No ssh login is waiting for an answer."))) }
    }

    static func loginAskpass(
        for askpass: MachineAskpass, program: URL? = askpassProgram(), socketPath: String = ControlServer.socketPath
    ) -> LoginAskpass? {
        program.map {
            LoginAskpass(
                program: $0,
                environment: [
                    ControlEndpoint.askpassTokenKey: askpass.token, ControlEndpoint.environmentKey: socketPath,
                ])
        }
    }

    // `zen` ships beside the app binary, and `bin/run` builds it beside the dev one.
    static func askpassProgram(beside executable: URL? = Bundle.main.executableURL) -> URL? {
        guard let program = executable?.deletingLastPathComponent().appendingPathComponent("zen"),
            FileManager.default.isExecutableFile(atPath: program.path)
        else { return nil }
        return program
    }
}
