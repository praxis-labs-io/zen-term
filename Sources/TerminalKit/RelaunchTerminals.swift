import Foundation

/// One listing of a session's terminals, as a relaunch reads it.
public struct RelaunchTerminals: Equatable, Sendable {
    public let live: [LiveTerminal]
    /// The addresses whose program exited or was killed. The server drops such a record a day after it ended.
    public let endedForGood: Set<String>
    /// The id of the server's state store the listing came from.
    public let core: String?

    public init(live: [LiveTerminal] = [], endedForGood: Set<String> = [], core: String? = nil) {
        self.live = live
        self.endedForGood = endedForGood
        self.core = core
    }
}
