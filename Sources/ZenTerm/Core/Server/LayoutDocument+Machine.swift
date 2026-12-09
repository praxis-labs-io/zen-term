import Foundation

// Another machine's document holds addresses as that machine's server names them, and this Mac's server prefixes them
// with the machine's name: the Air's `t7` is `air/t7` here.
nonisolated extension LayoutDocument {
    static func qualified(_ address: String, by machine: String) -> String { "\(machine)/\(address)" }

    // Nil for an address on any other machine, which the owning machine's server has no name for.
    static func bare(_ address: String, on machine: String) -> String? {
        let prefix = "\(machine)/"
        guard address.hasPrefix(prefix) else { return nil }
        return String(address.dropFirst(prefix.count))
    }

    // As this Mac shows it. The core is the owning machine's, so it goes.
    func qualified(by machine: String) -> LayoutDocument {
        mappingTerminals(core: nil) { terminal in
            var terminal = terminal
            terminal.terminal = terminal.terminal.map { Self.qualified($0, by: machine) }
            return terminal
        }
    }

    // As `machine` stores it. A pane token is this Mac's, so it never goes into another machine's document.
    func bare(on machine: String, core: String?) -> LayoutDocument {
        mappingTerminals(core: core) { terminal in
            var terminal = terminal
            terminal.terminal = terminal.terminal.flatMap { Self.bare($0, on: machine) }
            terminal.pane = nil
            return terminal
        }
    }

    private func mappingTerminals(core: String?, _ transform: (Terminal) -> Terminal) -> LayoutDocument {
        LayoutDocument(
            workspaces: workspaces.map { workspace in
                var workspace = workspace
                workspace.tabs = workspace.tabs.map { $0.mapTerminals(transform) }
                return workspace
            },
            core: core)
    }
}
