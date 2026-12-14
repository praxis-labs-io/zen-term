import AgentSetup
import ControlProtocol
import Foundation

final class AgentSetupOffer {
    enum Profile {
        case app, customCodex, external
    }

    private let defaults: UserDefaults
    private var checked: Set<ManagedAgent> = []

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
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
        guard !checked.contains(agent) else { return }
        if agent == .codex, profile != .app { return }
        if agent == .agy, profile == .external { return }
        checked.insert(agent)
        AgentCodeSetup.started(agent) { [weak self] result in
            guard let self, case .success(let startup) = result, isShown(startup, for: agent) else { return }
            show(startup)
        }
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
