import AgentSetup
import AppLog
import ControlProtocol
import Foundation

final class AgentSetupOffer {
    typealias StartupCompletion = @MainActor (Result<AgentCodeSetup.Startup, AgentSetupError>) -> Void
    typealias StartupCheck = @MainActor (ManagedAgent, @escaping StartupCompletion) -> Void

    enum Profile {
        case app, external
    }

    private var isPaused = false
    private var stopped = false
    private var generation = 0
    private var delayed: [ManagedAgent: AgentCodeSetup.Startup] = [:]
    private let defaults: UserDefaults
    private let checkStartup: StartupCheck
    private var prompts: [ManagedAgent: () -> Void] = [:]
    private var checked: Set<ManagedAgent> = []
    private var inFlight: Set<ManagedAgent> = []

    init(
        defaults: UserDefaults = .standard,
        checkStartup: @escaping StartupCheck = { agent, complete in
            AgentCodeSetup.started(agent) { complete($0) }
        }
    ) {
        self.defaults = defaults
        self.checkStartup = checkStartup
    }

    func pause() {
        generation += 1
        isPaused = true
    }

    func resume(report: (ManagedAgent, AgentCodeSetup.Startup) -> Void) {
        guard isPaused, !stopped else { return }
        isPaused = false
        let updates = delayed
        delayed.removeAll()
        for (agent, startup) in updates { report(agent, startup) }
    }

    func stop() {
        stopped = true
        delayed.removeAll()
    }

    func identified(
        _ name: String?, profile: Profile = .app,
        show: @escaping (ManagedAgent, AgentCodeSetup.Startup) -> Void
    ) {
        guard let name else { return }
        let program = AgentKey.of(name) == "claude" ? "claude" : AgentRoster.agentName(notifying: name, listed: [])
        guard let program, let agent = ManagedAgent(rawValue: program == "antigravity" ? "agy" : program) else {
            return
        }
        started(agent, profile: profile) { show(agent, $0) }
    }

    func started(
        _ agent: ManagedAgent, profile: Profile = .app,
        show: @escaping (AgentCodeSetup.Startup) -> Void
    ) {
        guard !stopped, !isPaused, !checked.contains(agent) else { return }
        if agent == .agy, profile == .external { return }
        guard inFlight.insert(agent).inserted else { return }
        let generation = generation
        checkStartup(agent) { [weak self] result in
            guard let self, !stopped else { return }
            defer { inFlight.remove(agent) }
            switch result {
            case .success(let startup):
                switch startup {
                case .updated, .updateFailed:
                    checked.insert(agent)
                    if isPaused { delayed[agent] = startup } else { show(startup) }
                case .notInstalled, .edited, .current:
                    guard self.generation == generation else { return }
                    checked.insert(agent)
                    if isShown(startup, for: agent) { show(startup) }
                }
            case .failure(let error):
                Log.warning("Could not check setup for \(agent.displayName): \(error.message)", category: .config)
            }
        }
    }

    func trackPrompt(for agent: ManagedAgent, dismiss: @escaping () -> Void) {
        prompts[agent] = dismiss
    }

    func dismissPrompt(for agent: ManagedAgent) {
        prompts.removeValue(forKey: agent)?()
    }

    func decline(_ agent: ManagedAgent) {
        defaults.set(true, forKey: declinedKey(for: agent))
    }

    func skipUpdate(for agent: ManagedAgent, to version: String) {
        defaults.set(version, forKey: skippedVersionKey(for: agent))
    }

    private func isShown(_ startup: AgentCodeSetup.Startup, for agent: ManagedAgent) -> Bool {
        switch startup {
        case .notInstalled: !defaults.bool(forKey: declinedKey(for: agent))
        case .edited(let version):
            !defaults.bool(forKey: declinedKey(for: agent))
                && defaults.string(forKey: skippedVersionKey(for: agent)) != version
        case .updated, .updateFailed: true
        case .current: false
        }
    }

    private func declinedKey(for agent: ManagedAgent) -> String {
        "\(agent.rawValue.capitalized)SetupOfferDeclined"
    }

    private func skippedVersionKey(for agent: ManagedAgent) -> String {
        "\(agent.rawValue.capitalized)SetupUpdateSkippedVersion"
    }
}
