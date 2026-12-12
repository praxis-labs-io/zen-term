import TerminalKit

// What a machine needs a person to start, offered by its state.
enum MachineAction: Equatable {
    case logIn(machine: String)
    case update(machine: String)

    static let addName = "Add Machine"
    static let addTitle = "\(addName)…"

    // Update is offered only while the server is incompatible: a build that merely differs still connects.
    static func offered(for machine: TerminalKit.Machine) -> MachineAction? {
        switch machine.state {
        case .needsLogin: .logIn(machine: machine.name)
        case .needsUpdate: .update(machine: machine.name)
        case .connected, .connecting, .unreachable: nil
        }
    }

    var title: String {
        switch self {
        case .logIn(let machine): "Log In to \(machine)"
        case .update(let machine): "Update \(machine)"
        }
    }

    var machine: String {
        switch self {
        case .logIn(let machine), .update(let machine): machine
        }
    }

    var job: MachineSetup.Job {
        switch self {
        case .logIn(let machine): .logIn(machine: machine)
        case .update(let machine): .update(machine: machine)
        }
    }
}
