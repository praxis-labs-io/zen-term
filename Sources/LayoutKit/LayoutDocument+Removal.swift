import Foundation

import ZenTermCore

extension LayoutDocument {
    /// The document without the panes, drawers, Scratch and float panes whose terminal is in `addresses`. A tab whose
    /// pane tree they empty goes with them, as does a workspace left with no tab.
    public func removingTerminals(_ addresses: Set<String>) -> LayoutDocument {
        coreTransform { try layoutRemovingTerminals(json: $0, addresses: Array(addresses)) }
    }

    /// The document without tab `key`, and without its workspace when that was its only tab.
    public func removingTab(_ key: UUID) -> LayoutDocument {
        coreTransform { try layoutRemovingTab(json: $0, tabKey: key.uuidString) }
    }

    /// The document without workspace `key`.
    public func removingWorkspace(_ key: UUID) -> LayoutDocument {
        coreTransform { try layoutRemovingWorkspace(json: $0, workspaceKey: key.uuidString) }
    }
}

extension LayoutDocument.Pane {
    /// The tree without the leaves whose terminal is in `addresses`, a split collapsing to its other side. Nil when
    /// no leaf is left.
    public func removing(_ addresses: Set<String>) -> LayoutDocument.Pane? {
        switch self {
        case .leaf(let terminal):
            return terminal.terminal.map(addresses.contains) == true ? nil : self
        case .split(let axis, let ratio, let a, let b):
            switch (a.removing(addresses), b.removing(addresses)) {
            case (let a?, let b?): return .split(axis: axis, ratio: ratio, a: a, b: b)
            case (let side?, nil), (nil, let side?): return side
            case (nil, nil): return nil
            }
        }
    }
}

extension LayoutDocument {
    /// What a running app shows of this document another app wrote: a pane that names no terminal yet is left out,
    /// unless `shown` holds an unnamed pane of the same folder in that tab, matched in order. A tab left with no pane,
    /// and a workspace with no tab, wait too, until the writer names its terminal.
    public func withholdingUnnamed(shownIn shown: LayoutDocument) -> LayoutDocument {
        guard let shownJSON = try? JSONEncoder().encode(shown) else { return self }
        return coreTransform { try layoutWithholdingUnnamed(json: $0, shownJson: shownJSON) }
    }
}
