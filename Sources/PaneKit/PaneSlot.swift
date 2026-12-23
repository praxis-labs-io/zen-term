/// A place a pane takes in a tab's tiled layout.
public enum PaneSlot: Equatable, Sendable {
    /// Half of `pane`, on that side of it.
    case edge(of: PaneID, Direction)
    /// Between the two members the divider of this split separates, as a member of their run.
    case divider(SplitID)
    /// A full-height or full-width member at that edge of the layout.
    case rootEdge(Direction)
    /// The place `with` holds, which takes the placed pane's place in return. Only for a pane already in the layout.
    case swap(with: PaneID)
    /// The end of the root run: the right of a row, the bottom of a column. One pane counts as a row.
    case rootEnd
}
