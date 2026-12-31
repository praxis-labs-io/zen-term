#if DEBUG
    import ControlProtocol
    import Foundation
    import TerminalKit

    extension MachineAdds {
        // In memory, so the debug preview never reaches a real host. Each one shows another way an add can go.
        static func preview() -> MachineAdds {
            let network = PreviewNetwork()
            let adds = MachineAdds(
                access: Access(
                    machines: { network.machines }, makeSetup: { network.setup },
                    hosts: { ["build-server", "linux-box", "offline-box"] }),
                session: Session(
                    host: MachineSetups.Host(present: { _, _ in false }, close: {}), report: { _, _ in true }))
            network.onChange = { [weak adds] in adds?.machinesChanged() }
            return adds
        }
    }

    private final class PreviewNetwork {
        private(set) var machines = [
            Machine(id: "preview-mini", name: "mac-mini", state: .connected, target: "mac-mini")
        ]
        private let logins = MachineLogins()
        var onChange: () -> Void = {}

        func setup(_ job: MachineSetup.Job) -> MachineSetup {
            MachineSetup(
                job: job,
                runner: MachineSetup.Runner(
                    add: { [self] add, askpass, _ in try await run(add, askpass) }, change: { _, _, _ in },
                    claim: { _ in .untracked }),
                logins: logins
            ) {
                LoginAskpass(
                    program: URL(fileURLWithPath: "/"), environment: [ControlEndpoint.askpassTokenKey: $0.token])
            }
        }

        private func run(_ add: MachineAdd, _ askpass: LoginAskpass?) async throws -> AddedMachine {
            try await Task.sleep(for: .seconds(Motion.Linger.ack))
            if add.target == "offline-box" { throw MachineRefused(kind: "unreachable", message: "Connection refused") }
            if !add.installs {
                try await trust(add.target, askpass)
                if add.target == "linux-box" { throw MachineRefused(kind: "hc_missing", message: "no server") }
            }
            let added = AddedMachine(
                name: add.name ?? add.target, target: add.target, os: "linux", keepsRunningAfterLogout: !add.installs,
                lingerUser: "me")
            machines.append(Machine(id: add.target, name: added.name, state: .connected, target: add.target))
            onChange()
            return added
        }

        private func trust(_ target: String, _ askpass: LoginAskpass?) async throws {
            let token = askpass?.environment[ControlEndpoint.askpassTokenKey] ?? ""
            let prompt =
                "The authenticity of host '\(target)' can't be established.\n"
                + "ED25519 key fingerprint is SHA256:p2QAMXNIC1TJYWeIOttrVc98/R1BUFWu3/LiyKgUfQM.\n"
                + "Continue connecting (yes/no/[fingerprint])?"
            _ = try await withCheckedThrowingContinuation { answered in
                _ = logins.ask(prompt, sshPID: nil, token: token, hangup: ControlHangup()) { answered.resume(with: $0) }
            }
        }
    }
#endif
