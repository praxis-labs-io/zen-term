import Foundation

#if canImport(ZenTermCore)
    import ZenTermCore
#endif

// A machine's document holds its own terminals bare and another machine's by that machine's server id, as `zen.parent`
// labels do, since each Mac names a machine its own way. This Mac names the Air's `t7` as `air/t7`.
extension LayoutDocument {
    /// The server ids this Mac knows: its own, and each added machine's under this Mac's name for it.
    public struct ServerIDs: Equatable, Sendable {
        public var core: String?
        public var byName: [String: String]

        public init(core: String?, byName: [String: String] = [:]) {
            self.core = core
            self.byName = byName
        }

        /// The server id of `machine`, this Mac's own for nil. Nil when this Mac does not know it.
        public func id(of machine: String?) -> String? { machine.map { byName[$0] } ?? core }

        func name(ofServer id: String) -> String? { byName.first { $0.value == id }?.key }
    }

    /// `address`, as `owner`'s document stores it, as this Mac's server names it. A nil `owner` is this Mac's own
    /// document. A server id `ids` lacks stays as it is, so writing the document back keeps it.
    public static func seen(_ address: String, from owner: String?, ids: ServerIDs) -> String {
        #if canImport(ZenTermCore)
            return layoutSeenAddress(address: address, owner: owner, core: ids.core, byName: ids.byName)
        #else
            guard let slash = address.firstIndex(of: "/") else { return owner.map { "\($0)/\(address)" } ?? address }
            let (id, terminal) = (String(address[..<slash]), address[address.index(after: slash)...])
            if id == ids.core { return String(terminal) }
            return ids.name(ofServer: id).map { "\($0)/\(terminal)" } ?? address
        #endif
    }

    /// `address`, as this Mac's server names it, as `owner`'s document stores it. A machine `ids` lacks stays as it
    /// is. Nil for this Mac's own terminal while its server id is unknown.
    public static func stored(_ address: String, on owner: String?, ids: ServerIDs) -> String? {
        #if canImport(ZenTermCore)
            return layoutStoredAddress(address: address, owner: owner, core: ids.core, byName: ids.byName)
        #else
            let slash = address.firstIndex(of: "/")
            let machine = slash.map { String(address[..<$0]) }
            let terminal = slash.map { String(address[address.index(after: $0)...]) } ?? address
            if machine == owner { return terminal }
            guard let id = ids.id(of: machine) else { return machine == nil ? nil : address }
            return "\(id)/\(terminal)"
        #endif
    }

    /// The document `owner` stores as this Mac sees it, with no core when `owner` is another machine.
    public func seen(from owner: String?, ids: ServerIDs) -> LayoutDocument {
        mappingTerminals(core: owner == nil ? core : nil) { terminal in
            var terminal = terminal
            terminal.terminal = terminal.terminal.map { Self.seen($0, from: owner, ids: ids) }
            return terminal
        }
    }

    /// The document as `owner` stores it, with `core`. A pane token is this Mac's, so none goes in another machine's.
    public func stored(on owner: String?, core: String?, ids: ServerIDs) -> LayoutDocument {
        mappingTerminals(core: core) { terminal in
            var terminal = terminal
            terminal.terminal = terminal.terminal.flatMap { Self.stored($0, on: owner, ids: ids) }
            if owner != nil { terminal.pane = nil }
            return terminal
        }
    }

    /// True when a server store other than the one with id `core` wrote it. A store made anew, such as one copied to
    /// another Mac, numbers its terminals from the start again. False when either id is unknown.
    public func isFromAnotherStore(than core: String?) -> Bool {
        guard let recorded = self.core, let core else { return false }
        return recorded != core
    }

    /// The document with no terminal addresses when another store than `core` wrote it, else unchanged.
    public func forgettingTerminals(unlessWrittenBy core: String?) -> LayoutDocument {
        guard isFromAnotherStore(than: core) else { return self }
        return mappingTerminals(core: self.core) { terminal in
            var terminal = terminal
            terminal.terminal = nil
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
