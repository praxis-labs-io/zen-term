import Foundation

// Another machine's document holds addresses as that machine's server names them, and this Mac's server prefixes them
// with the machine's name: the Air's `t7` is `air/t7` here.
extension LayoutDocument {
    /// `address` as this Mac's server names another machine's terminal.
    public static func qualified(_ address: String, by machine: String) -> String { "\(machine)/\(address)" }

    /// `address` as `machine`'s own server names it, nil when it is not one of that machine's.
    public static func bare(_ address: String, on machine: String) -> String? {
        let prefix = "\(machine)/"
        guard address.hasPrefix(prefix) else { return nil }
        return String(address.dropFirst(prefix.count))
    }

    /// The document as this Mac sees `machine`'s, which carries no core: the core is the owning machine's.
    public func qualified(by machine: String) -> LayoutDocument {
        mappingTerminals(core: nil) { terminal in
            var terminal = terminal
            terminal.terminal = terminal.terminal.map { Self.qualified($0, by: machine) }
            return terminal
        }
    }

    /// The document as `machine` stores it, with `core`. A pane token is this Mac's, so it never goes in.
    public func bare(on machine: String, core: String?) -> LayoutDocument {
        mappingTerminals(core: core) { terminal in
            var terminal = terminal
            terminal.terminal = terminal.terminal.flatMap { Self.bare($0, on: machine) }
            terminal.pane = nil
            return terminal
        }
    }

    /// Every workspace's every terminal through `transform`, with `core`.
    public func mappingTerminals(core: String?, _ transform: (Terminal) -> Terminal) -> LayoutDocument {
        LayoutDocument(
            workspaces: workspaces.map { workspace in
                var workspace = workspace
                workspace.tabs = workspace.tabs.map { $0.mapTerminals(transform) }
                return workspace
            },
            core: core)
    }
}
