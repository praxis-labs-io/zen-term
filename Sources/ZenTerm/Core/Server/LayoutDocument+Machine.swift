import Foundation
import TerminalKit

// Another machine's document holds addresses as that machine's server names them, and this Mac's server prefixes them
// with the machine's name: the Air's `t7` is `air/t7` here.
nonisolated extension LayoutDocument {
    static func qualified(_ address: String, by machine: String) -> String { "\(machine)/\(address)" }

    static func bare(_ address: String, on machine: String) -> String? {
        let prefix = "\(machine)/"
        guard address.hasPrefix(prefix) else { return nil }
        return String(address.dropFirst(prefix.count))
    }

    // The core is the owning machine's, so this Mac's view of the document has none.
    func qualified(by machine: String) -> LayoutDocument {
        mappingTerminals(core: nil) { terminal in
            var terminal = terminal
            terminal.terminal = terminal.terminal.map { Self.qualified($0, by: machine) }
            return terminal
        }
    }

    // A pane token is this Mac's, so it never goes into another machine's document.
    func bare(on machine: String, core: String?) -> LayoutDocument {
        mappingTerminals(core: core) { terminal in
            var terminal = terminal
            terminal.terminal = terminal.terminal.flatMap { Self.bare($0, on: machine) }
            terminal.pane = nil
            return terminal
        }
    }

    // A pane another Mac added keeps the token its terminal's label carries, the one that Mac gave it.
    func takingTokens(from live: [LiveTerminal]) -> LayoutDocument {
        let tokens = Dictionary(
            live.compactMap { terminal in
                terminal.labels[ServerLabel.pane].flatMap(Int.init).map { (terminal.address, $0) }
            }
        ) { first, _ in first }
        return mappingTerminals(core: core) { terminal in
            var terminal = terminal
            if terminal.pane == nil, let address = terminal.terminal { terminal.pane = tokens[address] }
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
