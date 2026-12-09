import Foundation

/// A change to an added machine that the server's CLI makes.
public enum MachineChange: Sendable, Equatable {
    /// Gives the machine a new name here. Addresses with the old one stop working.
    case rename(to: String)
    /// Logs in again, asking through `askpass` when one is given, and dials the machine.
    case logIn(askpass: LoginAskpass?)
    /// Copies this Mac's server to the machine and restarts its server there. Its terminals keep running.
    case update
    /// Forgets the machine here. Its terminals keep running there.
    case remove

    func arguments(machine: String) -> [String] {
        switch self {
        case .rename(let name): ["rename", machine, name, "--json"]
        case .logIn: ["login", machine, "--askpass", "--json"]
        case .update: ["update", machine, "--json"]
        case .remove: ["rm", machine, "--json"]
        }
    }

    // `login` exits 0 once ssh lets it in, whatever the dial after it found, and prints the machine's line.
    func unconnected(printed: Data) -> MachineRefused? {
        guard case .logIn = self else { return nil }
        let object = (try? JSONSerialization.jsonObject(with: printed)) as? [String: Any]
        let state = object?["state"] as? String
        guard state != "connected" else { return nil }
        let why = (object?["why"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let message =
            switch state {
            case "needs_update": "its ZenTerm Server needs an update"
            case "needs_login": "it still needs a login"
            case "connecting": "it is still connecting"
            case "unreachable": why ?? "ZenTerm can't reach it"
            case let state?: "it is \(state)"
            case nil: "the login said nothing about the connection"
            }
        return MachineRefused(kind: state ?? "unknown", message: message)
    }

    var environment: [String: String] {
        guard case .logIn(let askpass?) = self else { return [:] }
        return askpass.processEnvironment
    }

    /// How long the CLI's own work may take, not counting time a person spends answering. A login dials the machine,
    /// and an update copies the server over the line.
    public var timeout: TimeInterval {
        switch self {
        case .rename, .remove: 60
        case .logIn, .update: 300
        }
    }
}
