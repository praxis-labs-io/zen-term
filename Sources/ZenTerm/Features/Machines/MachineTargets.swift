import Foundation
import TerminalKit

// What the Add Machine card suggests as a target: the former remote hosts first, then the Hosts in the ssh config,
// and never a target already added.
nonisolated enum MachineTargets {
    static func suggestions(remoteHosts: [String], configHosts: [String], added: Set<String>) -> [String] {
        var seen = added
        return (remoteHosts + configHosts).filter { seen.insert(MachineAdd.storedTarget($0)).inserted }
    }

    // Reading both configs and their includes is file I/O, so it never runs on the main thread.
    @concurrent static func load(
        added: Set<String>, configRoot: URL, sshConfig: URL = SSHConfigFiles.userConfig
    ) async -> [String] {
        suggestions(
            remoteHosts: FormerRemoteHosts.aliases(configRoot: configRoot),
            configHosts: SSHConfigFiles.hosts(in: sshConfig), added: added)
    }
}
