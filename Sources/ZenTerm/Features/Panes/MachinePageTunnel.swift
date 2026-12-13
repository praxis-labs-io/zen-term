import Foundation
import PageKit

// One web pane's way to its machine's loopback ports, through the forwards `PageForwards` counts.
@MainActor
final class MachinePageTunnel: PageTunnel {
    let machine: String
    private weak var forwards: PageForwards?
    private var isClosed = false
    private var remotePorts: [Int: Int] = [:]

    init(machine: String, forwards: PageForwards) {
        self.machine = machine
        self.forwards = forwards
    }

    func open(_ url: URL) async throws -> URL {
        guard let forwards, let host = url.host(percentEncoded: false)?.lowercased() else { return url }
        let destination =
            if host == "localhost" || host.hasSuffix(".localhost") || host == "0.0.0.0" {
                "127.0.0.1"
            } else if host == "[::1]" {
                "::1"
            } else {
                host
            }
        let local = try await forwards.open(
            PageForwards.Key(machine: machine, host: destination, port: Self.port(of: url)), for: self)
        if isClosed {
            forwards.release(self)
        } else {
            remotePorts[local] = Self.port(of: url)
        }
        return Self.url(url, port: local)
    }

    func remote(_ url: URL) -> URL {
        guard PageAddress.isLoopback(url), let remote = remotePorts[Self.port(of: url)] else { return url }
        return Self.url(url, port: remote)
    }

    func carries(_ url: URL) -> Bool {
        PageAddress.isLoopback(url) && remotePorts[Self.port(of: url)] != nil
    }

    func close() {
        isClosed = true
        remotePorts.removeAll()
        forwards?.release(self)
    }

    private static func port(of url: URL) -> Int {
        url.port ?? (url.scheme?.lowercased() == "https" ? 443 : 80)
    }

    private static func url(_ url: URL, port: Int) -> URL {
        guard port != Self.port(of: url), var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url
        }
        parts.port = port
        return parts.url ?? url
    }
}
