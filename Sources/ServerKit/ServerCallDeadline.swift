import Foundation

// Each deadline sits past zen-server's own for the same call, so a server still answering reports its own error first.
enum ServerCallDeadline {
    static let onThisServer: TimeInterval = 15
    // zen-server waits up to its default `machine_timeout` for a machine's line to dial, then up to that again for the
    // forwarded call.
    static let machineTimeout: TimeInterval = 30
    static let forwarding = 2 * machineTimeout
    // What zen-server adds to an exec's own timeout to end everything the exec started.
    static let execTeardown: TimeInterval = 5

    static func seconds(for method: String, _ params: [String: Any]) -> TimeInterval {
        if method == "machine.exec" {
            let timeout = params["timeout"] as? TimeInterval ?? 0
            return timeout + forwarding + execTeardown + onThisServer
        }
        return params["on"] == nil ? onThisServer : forwarding + onThisServer
    }
}
