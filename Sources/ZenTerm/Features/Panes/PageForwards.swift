import AppLog
import Foundation
import TerminalKit
import WorktreeKit

// The forwards web panes on other machines ride, counted per pane, so the last pane to close ends each one.
@MainActor
final class PageForwards {
    struct Transport {
        let forward: @MainActor (_ host: String, _ port: Int, _ machine: String) async throws -> Int
        let unforward: @MainActor (_ host: String, _ port: Int, _ machine: String) async throws -> Void
    }

    struct Key: Hashable {
        let machine: String
        let host: String
        let port: Int
    }

    static let shared = PageForwards()

    var transport: Transport?
    private var localPorts: [Key: Int] = [:]
    private var riders: [Key: Set<ObjectIdentifier>] = [:]
    private var pending: [Key: Int] = [:]
    private var ending: [Key: Task<Void, Never>] = [:]

    init(transport: Transport? = nil) {
        self.transport = transport
    }

    static func use(_ server: TerminalServer?) {
        shared.transport = server.map { server in
            Transport(
                forward: { [weak server] host, port, machine in
                    guard let server else { throw MachineCommand.NoServer(machine: machine) }
                    return try await server.forward(host, port: port, on: machine)
                },
                unforward: { [weak server] host, port, machine in
                    try await server?.unforward(host, port: port, on: machine)
                })
        }
    }

    func tunnel(on machine: String) -> MachinePageTunnel {
        MachinePageTunnel(machine: machine, forwards: self)
    }

    func open(_ key: Key, for rider: AnyObject) async throws -> Int {
        guard let transport else { throw MachineCommand.NoServer(machine: key.machine) }
        pending[key, default: 0] += 1
        defer {
            let left = pending[key, default: 1] - 1
            pending[key] = left == 0 ? nil : left
            stopIfUnused(key)
        }
        if let teardown = ending[key] { await teardown.value }
        let port = try await transport.forward(key.host, key.port, key.machine)
        localPorts[key] = port
        riders[key, default: []].insert(ObjectIdentifier(rider))
        return port
    }

    func key(carriedBy localPort: Int, on machine: String) -> Key? {
        localPorts.first { $0.key.machine == machine && $0.value == localPort }?.key
    }

    func release(_ rider: AnyObject) {
        let id = ObjectIdentifier(rider)
        for (key, ids) in riders where ids.contains(id) {
            let left = ids.subtracting([id])
            riders[key] = left.isEmpty ? nil : left
            stopIfUnused(key)
        }
    }

    private func stopIfUnused(_ key: Key) {
        guard riders[key] == nil, pending[key] == nil, localPorts.removeValue(forKey: key) != nil,
            let transport
        else { return }
        ending[key] = Task {
            defer { self.ending[key] = nil }
            do {
                try await transport.unforward(key.host, key.port, key.machine)
            } catch {
                Log.info(
                    "ending the forward of \(key.host):\(key.port) on \(key.machine) failed: \(error)",
                    category: .server)
            }
        }
    }
}
