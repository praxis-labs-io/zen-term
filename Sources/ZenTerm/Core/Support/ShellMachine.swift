import Foundation
import ServerKit
import TerminalKit

// The machine a shell launch runs on: this Mac, or another by what its server calls it and the facts it reports.
enum ShellMachine: Equatable {
    case thisMac
    case machine(String, MachineFacts)

    // A server too old to report its shell starts the account's own login shell, which `$SHELL` names there.
    static let unreportedShell = [
        "/bin/sh", "-c",
        bySHELL(
            csh: PaneLaunchScript.loginArgv("csh").dropFirst().joined(separator: " "),
            other: PaneLaunchScript.loginArgv("sh").dropFirst().joined(separator: " ")),
    ]

    // An sh script that runs `$SHELL` with the arguments for its family, or /bin/sh when it is unset.
    static func bySHELL(csh: String, other: String) -> String {
        #"case "${SHELL##*/}" in csh|tcsh) exec "$SHELL" "# + csh + #";; *) exec "${SHELL:-/bin/sh}" "# + other
            + ";; esac"
    }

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

    // The `shell` config key is this Mac's: a path like /opt/homebrew/bin/fish does not exist on another machine.
    var shellArgv: [String] {
        switch self {
        case .thisMac:
            guard let custom = GeneralConfig.current.shell else {
                return PaneLaunchScript.loginArgv(ShellLaunch.userShell)
            }
            let args = GeneralConfig.current.shellArgs
            return args.isEmpty ? PaneLaunchScript.loginArgv(custom) : [custom] + args
        case .machine(_, let facts):
            return facts.shell?.first.map { PaneLaunchScript.loginArgv($0) } ?? Self.unreportedShell
        }
    }

    // Left unnamed, libghostty starts this Mac's login shell, which is no other machine's.
    var namesShell: Bool {
        if case .thisMac = self { return GeneralConfig.current.shell != nil }
        return true
    }
}
