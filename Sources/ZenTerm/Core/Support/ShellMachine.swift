import Foundation
import ServerKit
import TerminalKit
import WorktreeKit
import ZenTermCore

// The machine a shell launch runs on: this Mac, or another by what its server calls it and the facts it reports.
enum ShellMachine: Equatable {
    case thisMac
    case machine(String, MachineFacts)

    // By its id, which the server takes in place of a name, so a rename while the pane starts still reaches it.
    static func on(_ machineID: String?, among machines: [TerminalKit.Machine]) -> ShellMachine {
        guard let machineID else { return .thisMac }
        var facts =
            machines.first { $0.id == machineID }?.facts ?? MachineFacts(home: nil, shell: nil, integration: nil)
        if facts.home == nil { facts.home = MachineCommand.knownHome(of: machineID)?.path }
        return .machine(machineID, facts)
    }

    // A server too old to report its home has it asked by `MachineCommand.home`, which runs in that home.
    static func named(_ name: String?, among machines: [TerminalKit.Machine]) -> ShellMachine {
        guard let name else { return .thisMac }
        var facts = machines.first { $0.name == name }?.facts ?? MachineFacts(home: nil, shell: nil, integration: nil)
        if facts.home == nil { facts.home = MachineCommand.knownHome(of: name)?.path }
        return .machine(name, facts)
    }

    // Nil when the float's terminal runs on the tab's own machine, so the tab's machine stands.
    static func ofFloat(at address: String, inTabOn machineID: String?, among machines: [TerminalKit.Machine])
        -> ShellMachine?
    {
        let name = TerminalAddress.machine(of: address)
        guard name != machineID.flatMap({ id in machines.first { $0.id == id }?.name }) else { return nil }
        return name.map { named($0, among: machines) } ?? .thisMac
    }

    // What the server calls the machine, its id or its name. Nil runs on this Mac.
    var name: String? {
        guard case .machine(let name, _) = self else { return nil }
        return name
    }

    // An app bundle's cwd is `/`, and a login shell doesn't `cd` home on its own. Nil leaves it to the machine's server.
    var home: URL? {
        switch self {
        case .thisMac: ShellLaunch.defaultCWD
        case .machine(_, let facts): facts.home.map { URL(fileURLWithPath: $0, isDirectory: true) }
        }
    }

    // Each machine's `shell` config key, read by its own server: a path like /opt/homebrew/bin/fish may exist only there.
    var shellArgv: [String] {
        switch self {
        case .thisMac:
            return ConfiguredShell(program: GeneralConfig.current.shell, arguments: GeneralConfig.current.shellArgs)
                .argv(accountShell: ShellLaunch.userShell)
        case .machine(_, let facts):
            return facts.shellArgv
        }
    }

    // Left unnamed, libghostty starts this Mac's login shell, which is no other machine's.
    var namesShell: Bool {
        if case .thisMac = self { return GeneralConfig.current.shell != nil }
        return true
    }
}
