/// The machine a person last typed into a pane from, by the name zen gives that machine, and how long ago.
/// `machine` is nil for a machine this server has not added, which zen has no name for.
public struct LastTyped: Codable, Equatable, Sendable {
    public let machine: String?
    public let secondsAgo: Int

    public init(machine: String?, secondsAgo: Int) {
        self.machine = machine
        self.secondsAgo = secondsAgo
    }

    private enum CodingKeys: String, CodingKey {
        case machine
        case secondsAgo = "seconds_ago"
    }
}
