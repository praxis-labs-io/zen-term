import Foundation

extension LayoutDocument {
    /// The document without the panes, drawers and float panes whose terminal is in `addresses`. A tab whose pane tree
    /// they empty goes with them, as does a workspace left with no tab.
    public func removingTerminals(_ addresses: Set<String>) -> LayoutDocument {
        let ended: (Terminal?) -> Bool = { $0?.terminal.map(addresses.contains) == true }
        return LayoutDocument(
            workspaces: workspaces.compactMap { workspace in
                var workspace = workspace
                workspace.tabs = workspace.tabs.compactMap { tab in
                    guard let panes = tab.panes.removing(addresses) else { return nil }
                    var tab = tab
                    tab.panes = panes
                    if ended(tab.drawers.bottom) { tab.drawers.bottom = nil }
                    if ended(tab.drawers.right) { tab.drawers.right = nil }
                    tab.floats.removeAll { ended($0.pane) }
                    return tab
                }
                return workspace.tabs.isEmpty ? nil : workspace
            },
            core: core)
    }

    /// The document without tab `key`, and without its workspace when that was its only tab.
    public func removingTab(_ key: UUID) -> LayoutDocument {
        LayoutDocument(
            workspaces: workspaces.compactMap { workspace in
                var workspace = workspace
                workspace.tabs.removeAll { $0.key == key }
                return workspace.tabs.isEmpty ? nil : workspace
            },
            core: core)
    }

    /// The document without workspace `key`.
    public func removingWorkspace(_ key: UUID) -> LayoutDocument {
        LayoutDocument(workspaces: workspaces.filter { $0.key != key }, core: core)
    }
}

extension LayoutDocument.Pane {
    /// The tree without the leaves whose terminal is in `addresses`, a split collapsing to its other side. Nil when
    /// no leaf is left.
    public func removing(_ addresses: Set<String>) -> LayoutDocument.Pane? {
        keepingTerminals { $0.terminal.map(addresses.contains) != true }
    }

    /// Keeps the matching leaves and collapses a split that loses one side.
    public func keepingTerminals(where keep: (LayoutDocument.Terminal) -> Bool) -> LayoutDocument.Pane? {
        switch self {
        case .leaf(let terminal):
            return keep(terminal) ? self : nil
        case .split(let axis, let ratio, let a, let b):
            switch (a.keepingTerminals(where: keep), b.keepingTerminals(where: keep)) {
            case (let a?, let b?): return .split(axis: axis, ratio: ratio, a: a, b: b)
            case (let side?, nil), (nil, let side?): return side
            case (nil, nil): return nil
            }
        }
    }
}
