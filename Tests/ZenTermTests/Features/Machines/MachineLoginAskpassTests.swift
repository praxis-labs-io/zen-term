import ControlProtocol
import Foundation
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
@Suite(.leakChecked)
struct MachineLoginAskpassTests {
    private let logins = MachineLogins(after: { _, _ in })
    private let path = "/tmp/zt-machine-askpass-\(getpid())-\(UInt16.random(in: .min ... .max)).sock"

    private func serving(_ body: () async throws -> Void) async throws {
        var responder = ControlResponder(windows: { [] }, keyWindow: { nil })
        responder.machineLogins = logins
        let server = ControlServer(placement: .fixed(path)) { request, hangup, reply in
            responder.respond(to: request, hangup: hangup, reply: reply)
        }
        server.start()
        defer { server.stop() }
        try await body()
    }

    private nonisolated static func ask(_ prompt: String, token: String, at path: String) -> Task<String, Never> {
        Task.detached {
            guard let fd = try? UnixSocket.connect(to: path) else { return "" }
            defer { close(fd) }
            let request = ControlRequest(
                id: 1, cmd: .sshAskpass, args: ControlArgs(token: token, prompt: prompt, sshPID: 9))
            guard let data = try? ControlWire.line(request), UnixSocket.writeAll(data, to: fd) else { return "" }
            var bytes = Data()
            var byte: UInt8 = 0
            while read(fd, &byte, 1) == 1, byte != 0x0A { bytes.append(byte) }
            return String(decoding: bytes, as: UTF8.self)
        }
    }

    private struct NoAnswer: Error {}

    private func response(_ reply: String) throws -> ControlResponse<AskpassResult> {
        try JSONDecoder().decode(ControlResponse<AskpassResult>.self, from: Data(reply.utf8))
    }

    private func answer(of reply: String) throws -> String {
        guard let result = try response(reply).result else { throw NoAnswer() }
        return result.answer.text
    }

    @Test func aHostKeyThenAPassword_reachTheLogin_andTheAnswersGoBackOverTheSocket() async throws {
        let askpass = logins.begin()
        try await serving {
            let hostKey = Self.ask(
                "The authenticity of host 'box (10.0.0.2)' can't be established.\n"
                    + "ED25519 key fingerprint is SHA256:abc123.\n"
                    + "Are you sure you want to continue connecting (yes/no/[fingerprint])? ",
                token: askpass.token, at: path)
            await waitUntil("the host key question") { askpass.question != nil }
            #expect(
                askpass.question
                    == MachineLoginQuestion(
                        prompt: .hostKey(type: "ED25519", fingerprint: "SHA256:abc123"), isRetry: false))
            askpass.trustHostKey()
            let trusted = try answer(of: await hostKey.value)
            #expect(trusted == "yes")

            let password = Self.ask("me@box's password: ", token: askpass.token, at: path)
            await waitUntil("the password question") { askpass.question != nil }
            #expect(
                askpass.question
                    == MachineLoginQuestion(prompt: .secret(headline: "Enter your password"), isRetry: false))
            askpass.answer(AskpassAnswer("hunter2"))
            let typed = try answer(of: await password.value)
            #expect(typed == "hunter2")
            #expect(askpass.question == nil)
        }
    }

    @Test func aTokenNoLoginHolds_isNotFound_andAnEndedLoginStopsAnswering() async throws {
        let askpass = logins.begin()
        try await serving {
            let guess = await Self.ask("Password: ", token: "guess", at: path).value
            let guessed = try response(guess).error?.code
            #expect(guessed == .notFound)

            logins.end(askpass)
            let ended = await Self.ask("Password: ", token: askpass.token, at: path).value
            #expect(askpass.question == nil)
            let refused = try response(ended).error?.code
            #expect(refused == .notFound)
        }
    }

    @Test func aDeclinedQuestion_failsTheAskpassSoSSHReadsNo() async throws {
        let askpass = logins.begin()
        try await serving {
            let asked = Self.ask("Continue (yes/no)? ", token: askpass.token, at: path)
            await waitUntil("the question") { askpass.question != nil }
            askpass.decline()
            let reply = await asked.value
            #expect(throws: (any Error).self) { try answer(of: reply) }
        }
    }

    @Test func theLoginsAskpass_carriesItsTokenAndTheControlSocket_toZen() throws {
        let askpass = logins.begin()
        let zen = URL(fileURLWithPath: "/Applications/ZenTerm.app/Contents/MacOS/zen")

        let login = try #require(MachineLogins.loginAskpass(for: askpass, program: zen, socketPath: "/tmp/c.sock"))

        #expect(login.program == zen)
        #expect(
            login.environment == [
                ControlEndpoint.askpassTokenKey: askpass.token, ControlEndpoint.environmentKey: "/tmp/c.sock",
            ])
        #expect(MachineLogins.loginAskpass(for: askpass, program: nil) == nil)
    }
}
