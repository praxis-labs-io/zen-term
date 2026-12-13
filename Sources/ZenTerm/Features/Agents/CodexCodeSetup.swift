import AgentSetup
import Foundation

enum CodexCodeSetup {
    enum Change { case install, remove }

    #if DEBUG
        static var environmentOverrideForTesting: [String: String]?
        static var filesOverrideForTesting: SessionHookFiles?
    #endif

    private static let queue = DispatchQueue(label: "com.zenterm.codex-setup", qos: .userInitiated)

    private static var environment: [String: String] {
        #if DEBUG
            if let environmentOverrideForTesting { return environmentOverrideForTesting }
        #endif
        return ProcessInfo.processInfo.environment
    }

    static var folderName: String {
        let path = environment["CODEX_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? "~/.codex"
        return PathDisplay.abbreviatingHome(path)
    }

    static func refresh(
        applying change: Change? = nil,
        completion: @escaping (Result<SessionHookSetup.State, ClaudeSetupError>) -> Void
    ) {
        let environment = environment
        var files: SessionHookFiles?
        #if DEBUG
            files = filesOverrideForTesting
        #endif
        queue.async { [environment, files] in
            let result = Result { () throws(ClaudeSetupError) -> SessionHookSetup.State in
                guard let files = files ?? SessionHookFiles.bundledCodex() else {
                    throw ClaudeSetupError(
                        message: "ZenTerm can't find the Codex setup it ships with. Reinstall ZenTerm.")
                }
                let setup = SessionHookSetup.codex(environment: environment, files: files)
                switch change {
                case .install: _ = try setup.install()
                case .remove: _ = try setup.remove()
                case nil: break
                }
                return try setup.state()
            }
            DispatchQueue.main.async { completion(result) }
        }
    }
}
