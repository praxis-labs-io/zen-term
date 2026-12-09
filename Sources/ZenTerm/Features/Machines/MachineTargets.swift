import Foundation
import TerminalKit

// What the Add Machine card suggests as a target: the old remote hosts first, then the Hosts in the ssh config, and
// never a target already added.
nonisolated enum MachineTargets {
    static func suggestions(remoteHosts: [String], configHosts: [String], added: Set<String>) -> [String] {
        var seen = added
        return (remoteHosts + configHosts).filter { seen.insert(MachineAdd.storedTarget($0)).inserted }
    }

    // Reading the config and its includes is file I/O, so it never runs on the main thread.
    @concurrent static func load(
        remoteHosts: [String], added: Set<String>, config: URL = SSHConfigFiles.userConfig
    ) async -> [String] {
        suggestions(remoteHosts: remoteHosts, configHosts: SSHConfigFiles.hosts(in: config), added: added)
    }
}
