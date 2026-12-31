import AgentSetup
import Foundation
import ServerKit
import WorktreeKit

final class OnboardingReadyAgents {
    enum ProbeResult: Equatable, Sendable {
        case found(Set<ManagedAgent>)
        case failed
    }

    typealias Probe = (@escaping (ProbeResult) -> Void) -> Void

    private var generation = 0
    private var confirmation: ((ManagedAgent?) -> Void)?
    private(set) var isChecking = false
    private(set) var probeFailed = false
    private(set) var agent: ManagedAgent?
    private(set) var isConnected = false
    var onChange: () -> Void = {}

    func refresh(
        read: (ManagedAgent, @escaping AgentOptIn.Setup.Completion) -> Void, probe: Probe,
        then done: ((ManagedAgent?) -> Void)? = nil
    ) {
        generation += 1
        confirmation = done
        let request = generation
        isChecking = true
        onChange()
        var pending = Set(ManagedAgent.allCases)
        var connected: Set<ManagedAgent> = []
        var result: ProbeResult?
        let settle = { [weak self] in
            guard let self, generation == request, pending.isEmpty, let result else { return }
            switch result {
            case .found(let installed): agent = Self.preferred(installed: installed, connected: connected)
            case .failed: agent = nil
            }
            isConnected = agent.map(connected.contains) ?? false
            probeFailed = result == .failed
            isChecking = false
            onChange()
            guard generation == request else { return }
            let confirmed = confirmation
            confirmation = nil
            confirmed?(agent)
        }
        for agent in ManagedAgent.allCases {
            read(agent) { result in
                if result == .success(.current) { connected.insert(agent) }
                pending.remove(agent)
                settle()
            }
        }
        probe { checked in
            result = checked
            settle()
        }
    }

    func cancelConfirmation() { confirmation = nil }

    func cancel() {
        cancelConfirmation()
        generation += 1
        agent = nil
        isConnected = false
        isChecking = false
        probeFailed = false
    }

    static func preferred(installed: Set<ManagedAgent>, connected: Set<ManagedAgent>) -> ManagedAgent? {
        let order: [ManagedAgent] = [.claude, .pi, .agy]
        return order.first { installed.contains($0) && connected.contains($0) }
            ?? order.first(where: installed.contains)
    }

    static func probe(_ done: @escaping (ProbeResult) -> Void) {
        let shell = ShellMachine.thisMac.shellArgv
        Task { @MainActor in done(await installed(in: shell)) }
    }

    @concurrent
    private static func installed(in shell: [String]) async -> ProbeResult {
        let argv = probeArguments(in: shell)
        return interpret(MachineCommand.run(argv, in: nil, on: .thisMac, timeout: 5))
    }

    nonisolated static func probeArguments(in shell: [String]) -> [String] {
        var argv = PaneLaunchScript.loginArgv(in: shell) { _ in
            let checks = ManagedAgent.allCases.map { agent in
                "/usr/bin/which \(agent.rawValue) >/dev/null && /bin/echo zenterm-found-\(agent.rawValue)"
            }
            return (checks + ["/bin/echo zenterm-probe-complete"]).joined(separator: "; ")
        }
        // A background zsh can stop on SIGTTIN before reading its startup files if the app has a terminal.
        if URL(fileURLWithPath: argv[0]).lastPathComponent == "zsh", let command = argv.firstIndex(of: "-c") {
            argv.insert("+m", at: command)
        }
        return argv
    }

    nonisolated static func interpret(_ result: Result<Subprocess.Output, Error>) -> ProbeResult {
        guard case .success(let output) = result, output.status == 0 else { return .failed }
        let lines = Set(output.stdout.split(whereSeparator: \.isNewline))
        guard lines.contains("zenterm-probe-complete") else { return .failed }
        return .found(Set(ManagedAgent.allCases.filter { lines.contains("zenterm-found-\($0.rawValue)") }))
    }
}
