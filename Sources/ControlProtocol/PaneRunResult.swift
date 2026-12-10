/// The pane `zen pane run` opened, by token and by its terminal's address, and how its first task went. `firstTask` is
/// absent when there was no task.
public struct PaneRunResult: ControlPayload, Equatable {
    /// Nil for a pane on another machine that no app here has placed, which only its address names.
    public let pane: Int?
    public let address: String
    public let firstTask: FirstTask?
    /// True when the pane runs on a machine with no workspace to show it in.
    public let unshown: Bool?

    public init(pane: Int?, address: String, firstTask: FirstTask?, unshown: Bool? = nil) {
        self.pane = pane
        self.address = address
        self.firstTask = firstTask
        self.unshown = unshown
    }

    private enum CodingKeys: String, CodingKey {
        case pane, address, unshown
        case firstTask = "first_task"
    }
}
