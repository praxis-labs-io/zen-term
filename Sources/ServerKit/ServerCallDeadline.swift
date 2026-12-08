import Foundation

// Each deadline sits past zen-server's own for the same call, so a server still answering reports its own error first.
enum ServerCallDeadline {
    static let onThisServer: TimeInterval = 15
    // zen-server's default `machine_timeout`, spent once dialing a machine and once more on the forwarded call.
    static let machineTimeout: TimeInterval = 30
    static let forwarding = 2 * machineTimeout
    // What zen-server adds to an exec's own timeout to end everything the exec started.
    static let execTeardown: TimeInterval = 5

    static func seconds(for method: String, _ params: [String: Any]) -> TimeInterval {
        if method == "machine.exec" {
            let timeout = params["timeout"] as? TimeInterval ?? 0
            return timeout + forwarding + execTeardown + onThisServer
        }
        if method == "machine.connect" {
            return machineTimeout + onThisServer
        }
        let forwarded = params["on"] != nil || (params["terminal"] as? String)?.contains("/") == true
        return forwarded ? forwarding + onThisServer : onThisServer
    }
}
