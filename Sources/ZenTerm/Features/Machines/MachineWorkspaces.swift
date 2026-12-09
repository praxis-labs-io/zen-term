import AppLog
import Foundation
import TerminalKit

// Where a workspace on another machine opens: its home folder, and the workspaces its own file configures.
enum MachineWorkspaces {
    // Read from the machine's home, so a machine that sets XDG_CONFIG_HOME elsewhere lists none.
    static let configuredPath = ".config/zen-term/workspaces"
    // The folder a workspace opens in when the machine reports no home and `MachineCommand.home` cannot ask it.
    static let unknownHome = URL(fileURLWithPath: "/", isDirectory: true)

    // On main: at once when the machine's server reported its home, else after asking it off-main.
    static func home(of machine: String, among machines: [TerminalKit.Machine], then done: @escaping (URL) -> Void) {
        if let known = ShellMachine.named(machine, among: machines).home { return done(known) }
        DispatchQueue.global(qos: .userInitiated).async {
            let asked = MachineCommand.home(of: .remote(machine))
            DispatchQueue.main.async { done(asked ?? unknownHome) }
        }
    }

    static func folder(
        of config: Workspace?, on machine: String, among machines: [TerminalKit.Machine],
        then done: @escaping (URL) -> Void
    ) {
        if let config { return done(config.path) }
        home(of: machine, among: machines, then: done)
    }

    // A machine with no workspaces file, or one that cannot be read, configures none.
    // The machine can change while the picker is up or its home is asked for, so an opening checks it again.
    static func refusal(on machine: String, among machines: [TerminalKit.Machine], newerLayout: Set<String>)
        -> ToastContent?
    {
        if newerLayout.contains(machine) {
            return ToastContent(
                variant: .warning, title: "Workspace Not Opened",
                message: "Update ZenTerm to open workspaces on \(machine).")
        }
        guard machines.contains(where: { $0.name == machine && $0.state == .connected }) else {
            return ToastContent(
                variant: .warning, title: "Workspace Not Opened", message: "\(machine) isn't connected.")
        }
        return nil
    }

    static func newTitle(on machine: String) -> String { "New Workspace on \(machine)" }

    typealias FileRead = (_ path: String, _ machine: String) async throws -> String

    static func configured(
        on machine: String, among machines: [TerminalKit.Machine], through read: @escaping FileRead,
        then done: @escaping ([Workspace]) -> Void
    ) {
        home(of: machine, among: machines) { home in
            guard home != unknownHome else { return done([]) }
            Task {
                do {
                    let text = try await read(configuredPath, machine)
                    done(WorkspacesParser.parse(text, home: home))
                } catch {
                    Log.info("no configured workspaces read from \(machine): \(error)", category: .workspace)
                    done([])
                }
            }
        }
    }

    // Only a connected machine runs a new terminal, and one whose layout a newer app wrote is never written here.
    static func opensWorkspaces(_ machine: TerminalKit.Machine, newerLayout: Set<String>) -> Bool {
        machine.state == .connected && !newerLayout.contains(machine.name)
    }

    static func opening(among machines: [TerminalKit.Machine], newerLayout: Set<String>) -> [String] {
        machines.filter { opensWorkspaces($0, newerLayout: newerLayout) }.map(\.name)
    }
}
