import AgentSetup
import Foundation

enum AgentCodeSetup {
    enum Change {
        case install, remove
        case installIfMissing(resuming: Bool)
    }

    enum Startup: Equatable {
        case notInstalled
        case updated
        case updateFailed(AgentSetupError)
        case edited(version: String)
        case current
    }

    #if DEBUG
        static var testEnvironments: [ManagedAgent: [String: String]] = [:]
        static var testFiles: [ManagedAgent: BundledAgentFiles] = [:]
    #endif

    private static let queue = DispatchQueue(label: "com.zenterm.agent-setup", qos: .userInitiated)

    static func folderName(for agent: ManagedAgent) -> String {
        PathDisplay.abbreviatingHome(agent.configRoot(environment: environment(for: agent)).path)
    }

    static func summary(for agent: ManagedAgent, state: AgentSetupState) -> String {
        let folder = folderName(for: agent)
        if state == .newer, !agent.permitsReplacingEdits {
            return "Installed by a newer ZenTerm"
        }
        switch agent {
        case .claude: return "Skill and session hook in \(folder)"
        case .pi:
            return state == .conflict
                ? "Move skills/zen/SKILL.md out of \(folder)" : "Extension in \(folder)"
        case .agy: return "Plugin in \(folder)"
        }
    }

    static func refresh(
        _ agent: ManagedAgent, applying change: Change? = nil,
        completion: @escaping (Result<AgentSetupState, AgentSetupError>) -> Void
    ) {
        perform(agent, completion: completion) { setup throws(AgentSetupError) in
            switch change {
            case .install:
                if agent == .pi, try setup.state() == .newer { return .newer }
                _ = try setup.install()
            case .installIfMissing(let resuming): return try setup.installIfMissing(resuming: resuming)
            case .remove: _ = try setup.remove()
            case nil: break
            }
            return try setup.state()
        }
    }

    static func started(
        _ agent: ManagedAgent, completion: @escaping (Result<Startup, AgentSetupError>) -> Void
    ) {
        perform(agent, completion: completion) { setup throws(AgentSetupError) in
            switch try setup.startupState() {
            case .notInstalled: return .notInstalled
            case .edited: return agent.permitsReplacingEdits ? .edited(version: setup.files.version) : .current
            case .current, .newer, .conflict: return .current
            case .outdated:
                do throws(AgentSetupError) {
                    _ = try setup.install()
                    return .updated
                } catch {
                    return .updateFailed(error)
                }
            }
        }
    }

    private static func environment(for agent: ManagedAgent) -> [String: String] {
        #if DEBUG
            if let override = testEnvironments[agent] { return override }
        #endif
        return ProcessInfo.processInfo.environment
    }

    private static func perform<Outcome>(
        _ agent: ManagedAgent, completion: @escaping (Result<Outcome, AgentSetupError>) -> Void,
        _ work: @escaping (AgentSetup) throws(AgentSetupError) -> Outcome
    ) {
        let environment = environment(for: agent)
        var files: BundledAgentFiles?
        #if DEBUG
            files = testFiles[agent]
        #endif
        queue.async { [files] in
            let result = Result { () throws(AgentSetupError) -> Outcome in
                guard let files = files ?? BundledAgentFiles.bundled(for: agent) else {
                    let item = agent == .claude ? "skill" : "\(agent.displayName) setup"
                    throw AgentSetupError(message: "ZenTerm can't find the \(item) it ships with. Reinstall ZenTerm.")
                }
                return try work(AgentSetup(agent, files: files, environment: environment))
            }
            DispatchQueue.main.async { completion(result) }
        }
    }
}
