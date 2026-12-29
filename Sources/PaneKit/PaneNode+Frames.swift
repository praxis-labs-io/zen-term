import CoreGraphics
internal import ZenTermCore

extension PaneNode {
    /// Each pane's frame when the tree fills `rect` with `gap` between neighboring panes. A split's `a` side is nearer
    /// the origin, and a pane at its floor keeps it. Nil when the panes' floors do not fit `rect`.
    public func frames(in rect: CGRect, gap: Double) -> [PaneID: CGRect]? {
        guard let entries = paneNodeFrames(nodes: flatNodes, rect: rect.coreRect, gap: gap) else { return nil }
        return Dictionary(uniqueKeysWithValues: entries.map { (PaneID(Int($0.paneId)), $0.rect.cgRect) })
    }
}
