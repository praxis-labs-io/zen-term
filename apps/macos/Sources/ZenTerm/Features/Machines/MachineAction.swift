import TerminalKit

// What a machine needs a person to start, offered by its state.
enum MachineAction: Equatable {
    case reconnect(machine: String)
    case logIn(machine: String)
    case update(machine: String)

    static let addName = "Add Machine"
    static let addTitle = "\(addName)…"

    // Update is offered only while the server is incompatible: a build that merely differs still connects.
    static func offered(for machine: TerminalKit.Machine) -> MachineAction? {
        switch machine.state {
        case .unreachable: .reconnect(machine: machine.name)
        case .needsLogin: .logIn(machine: machine.name)
        case .needsUpdate: .update(machine: machine.name)
        case .connected, .connecting: nil
        }
    }

    var title: String {
        switch self {
        case .reconnect(let machine): "Reconnect \(machine)"
        case .logIn(let machine): "Log In to \(machine)"
        case .update(let machine): "Update \(machine)"
        }
    }

    var machine: String {
        switch self {
        case .reconnect(let machine), .logIn(let machine), .update(let machine): machine
        }
    }

    // A reconnect dials the machine as Edit Machine's does, with no setup card.
    var job: MachineSetup.Job? {
        switch self {
        case .reconnect: nil
        case .logIn(let machine): .logIn(machine: machine)
        case .update(let machine): .update(machine: machine)
        }
    }
}
