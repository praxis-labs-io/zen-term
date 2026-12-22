/// The layout `pane.move` or `pane.arrange` left a tab in: its canvas and each tiled pane's bounds in it.
public struct PaneLayoutResult: ControlPayload, Equatable {
    public let tab: String
    public let size: ListResult.Size?
    public let panes: [PaneBoundsResult]

    public init(tab: String, size: ListResult.Size?, panes: [PaneBoundsResult]) {
        self.tab = tab
        self.size = size
        self.panes = panes
    }
}
