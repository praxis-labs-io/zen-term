import AppLog
import Foundation
import TerminalKit
import WorktreeKit

// Where a workspace on another machine opens: its home folder, and the workspaces its own file configures.
enum MachineWorkspaces {
    // Read from the machine's home, so a machine that sets XDG_CONFIG_HOME elsewhere lists none.
    static let configuredPath = ".config/zen-term/workspaces"
    // The folder a workspace opens in when the machine reports no home and `MachineCommand.home` cannot ask it.
    static let unknownHome = URL(fileURLWithPath: "/", isDirectory: true)

    // On main: at once when the machine's server reported its home, else after asking it off-main.
    static func home(of machineID: String, among machines: [TerminalKit.Machine], then done: @escaping (URL) -> Void) {
        let machine = ShellMachine.on(machineID, among: machines)
        if let known = machine.home { return done(known) }
        let name = machine.name ?? machineID
        DispatchQueue.global(qos: .userInitiated).async {
            let asked = MachineCommand.home(of: .remote(name))
            DispatchQueue.main.async { done(asked ?? unknownHome) }
        }
    }

    static func folder(
        of config: Workspace?, on machineID: String?, among machines: [TerminalKit.Machine],
        then done: @escaping (URL) -> Void
    ) {
        if let config { return done(config.path) }
        guard let machineID else { return done(ShellLaunch.defaultCWD) }
        home(of: machineID, among: machines, then: done)
    }

    // The machine can change while the picker is up or its home is asked for, so an opening checks it again.
    static func refusal(on machineID: String?, among machines: [TerminalKit.Machine], newerLayout: Set<String>)
        -> ToastContent?
    {
        guard let machineID else { return nil }
        let listed = machines.first { $0.id == machineID }
        let machine = listed?.name ?? MachineNames.name(machineID)
        if newerLayout.contains(machineID) {
            return ToastContent(
                variant: .warning, title: "Workspace Not Opened",
                message: "Update ZenTerm to open workspaces on \(machine).")
        }
        guard listed?.state == .connected else {
            return ToastContent(
                variant: .warning, title: "Workspace Not Opened", message: "\(machine) isn't connected.")
        }
        return nil
    }

    static func newTitle(on machine: String) -> String { "New Workspace on \(machine)" }

    static func configured(
        on machine: String, among machines: [TerminalKit.Machine], through server: TerminalServer?,
        then done: @escaping ([Workspace]?) -> Void
    ) {
        guard let server else { return done(nil) }
        home(of: machines.first { $0.name == machine }?.id ?? machine, among: machines) { home in
            guard home != unknownHome else { return done(nil) }
            Task {
                do {
                    let text = try await server.readFile(configuredPath, on: machine)
                    done(WorkspacesParser.parse(text, home: home))
                } catch {
                    Log.info("no configured workspaces read from \(machine): \(error)", category: .workspace)
                    done(nil)
                }
            }
        }
    }

    // Only a connected machine runs a new terminal, and one whose layout a newer app wrote is never written here.
    static func opensWorkspaces(_ machine: TerminalKit.Machine, newerLayout: Set<String>) -> Bool {
        machine.state == .connected && !newerLayout.contains(machine.id)
    }

    static func opening(among machines: [TerminalKit.Machine], newerLayout: Set<String>) -> [TerminalKit.Machine] {
        machines.filter { opensWorkspaces($0, newerLayout: newerLayout) }
    }
}
