import Foundation

/// A change to an added machine that the server's CLI makes.
public enum MachineChange: Sendable, Equatable {
    /// Gives the machine a new name here. Addresses with the old one stop working.
    case rename(to: String)
    /// Logs in again, asking through `askpass` when one is given, and dials the machine.
    case logIn(askpass: URL?)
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

    // The CLI sets SSH_ASKPASS_REQUIRE itself under `--askpass`.
    var environment: [String: String] {
        guard case .logIn(let askpass?) = self else { return [:] }
        return ["SSH_ASKPASS": askpass.path]
    }

    // A login waits on ssh and a person, and an update copies the server over the line.
    var timeout: TimeInterval {
        switch self {
        case .rename, .remove: 60
        case .logIn, .update: 300
        }
    }
}
