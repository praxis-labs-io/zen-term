/// A page after `page.resize`: its token and the size it lays out at, absent when it fills its pane.
public struct PageResizeResult: ControlPayload, Equatable {
    public let pane: Int
    public let viewport: ListResult.Size?

    public init(pane: Int, viewport: ListResult.Size?) {
        self.pane = pane
        self.viewport = viewport
    }
}
