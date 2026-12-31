import AgentSetup
import Foundation
import ServerKit
import WorktreeKit

final class OnboardingReadyAgents {
    typealias Probe = (@escaping (Set<ManagedAgent>) -> Void) -> Void

    private var generation = 0
    private var confirmation: ((ManagedAgent?) -> Void)?
    private(set) var isChecking = false
    private(set) var agent: ManagedAgent?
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
        var installed: Set<ManagedAgent>?
        let settle = { [weak self] in
            guard let self, generation == request, pending.isEmpty, let installed else { return }
            agent = Self.preferred(installed: installed, connected: connected)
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
        probe { found in
            installed = found
            settle()
        }
    }

    func cancelConfirmation() { confirmation = nil }

    func cancel() {
        cancelConfirmation()
        generation += 1
        agent = nil
        isChecking = false
    }

    static func preferred(installed: Set<ManagedAgent>, connected: Set<ManagedAgent>) -> ManagedAgent? {
        let order: [ManagedAgent] = [.claude, .pi, .agy]
        return order.first { installed.contains($0) && connected.contains($0) }
            ?? order.first(where: installed.contains)
    }

    static func probe(_ done: @escaping (Set<ManagedAgent>) -> Void) {
        let shell = ShellMachine.thisMac.shellArgv
        Task { done(await installed(in: shell)) }
    }

    @concurrent
    private static func installed(in shell: [String]) async -> Set<ManagedAgent> {
        let argv = PaneLaunchScript.loginArgv(in: shell) { _ in
            ManagedAgent.allCases.map { agent in
                "/usr/bin/which \(agent.rawValue) >/dev/null && /bin/echo zenterm-found-\(agent.rawValue)"
            }.joined(separator: "; ")
        }
        guard case .success(let output) = MachineCommand.run(argv, in: nil, on: .thisMac, timeout: 5) else { return [] }
        let lines = Set(output.stdout.split(whereSeparator: \.isNewline))
        return Set(ManagedAgent.allCases.filter { lines.contains("zenterm-found-\($0.rawValue)") })
    }
}
