import Foundation

enum SSHHostsWriter {
    static let key = "ssh-host"

    static func add(_ host: SSHHostEntry, at index: Int? = nil, configRoot: URL = ConfigLoader.defaultRoot) throws {
        let current = GeneralConfig.current.sshHosts
        if index == nil, current.contains(where: { $0.alias == host.alias }) { return }
        var next = current.filter { $0.alias != host.alias }
        next.insert(host, at: min(max(index ?? next.count, 0), next.count))
        try write(next, over: current, configRoot: configRoot)
    }

    static func rename(_ alias: String, to name: String?, configRoot: URL = ConfigLoader.defaultRoot) throws {
        let current = GeneralConfig.current.sshHosts
        guard current.contains(where: { $0.alias == alias }) else { throw NoLongerListed() }
        let next = current.map { $0.alias == alias ? SSHHostEntry(alias: alias, name: name) : $0 }
        try write(next, over: current, configRoot: configRoot)
    }

    struct NoLongerListed: LocalizedError {
        var errorDescription: String? { "it's no longer in the host list" }
    }

    static func remove(_ alias: String, configRoot: URL = ConfigLoader.defaultRoot) throws {
        let current = GeneralConfig.current.sshHosts
        try write(current.filter { $0.alias != alias }, over: current, configRoot: configRoot)
    }

    // Each returns why the write failed, or nil once the config holds it and has reloaded.
    static func renameReloading(_ host: SSHHostEntry) -> String? {
        reloading("Couldn't save \(host.alias) to") { try rename(host.alias, to: host.name) }
    }

    static func removeReloading(_ alias: String) -> String? {
        reloading("Couldn't remove \(alias) from") { try remove(alias) }
    }

    private static func reloading(_ failure: String, _ write: () throws -> Void) -> String? {
        do { try write() } catch { return "\(failure) ZenTerm's config: \(error.localizedDescription)" }
        AppConfig.reload()
        return nil
    }

    private static func write(_ next: [SSHHostEntry], over current: [SSHHostEntry], configRoot: URL) throws {
        guard next != current else { return }
        try ConfigWriter.apply(sshHosts: next, configRoot: configRoot)
    }
}
