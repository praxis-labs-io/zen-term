import Foundation

// Each deadline sits past zen-server's own for the same call, so a server still answering reports its own error first.
enum ServerCallDeadline {
    static let onThisServer: TimeInterval = 15
    // zen-server's default `machine_timeout`, spent once dialing a machine and once more on the forwarded call.
    static let machineTimeout: TimeInterval = 30
    static let forwarding = 2 * machineTimeout
    // What zen-server adds to an exec's own timeout to end everything the exec started.
    static let execTeardown: TimeInterval = 5
    // zen-server holds a send for a person's draft until 60 seconds after their last key.
    static let draftHold: TimeInterval = 60
    // zen-server waits up to 60 seconds for a program's first idle or done report before it gives up on its task.
    static let firstTaskReady: TimeInterval = 60

    static func seconds(for method: String, _ params: [String: Any]) -> TimeInterval {
        let waited = params["timeout"] as? TimeInterval ?? 0
        if method == "terminal.wait" || method == "folder.watch" || method == "app.call" {
            return waited + route(params)
        }
        if method == "terminal.send" {
            return draftHold + (params["wait"] as? Bool == true ? waited : 0) + route(params)
        }
        if method == "terminal.run" {
            return (params["task"] != nil ? firstTaskReady : 0) + route(params)
        }
        if method == "machine.exec" {
            let timeout = params["timeout"] as? TimeInterval ?? 0
            return timeout + forwarding + execTeardown + onThisServer
        }
        if method == "machine.connect" || method == "machine.forward" {
            return machineTimeout + onThisServer
        }
        return route(params)
    }

    // A children wait also waits on the children the parent started on other machines.
    private static func route(_ params: [String: Any]) -> TimeInterval {
        let forwarded =
            params["on"] != nil || params["children"] != nil || (params["terminal"] as? String)?.contains("/") == true
        return forwarded ? forwarding + onThisServer : onThisServer
    }
}
