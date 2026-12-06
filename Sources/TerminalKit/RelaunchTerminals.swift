import Foundation

/// One listing of a session's terminals, as a relaunch reads it.
public struct RelaunchTerminals: Equatable, Sendable {
    public let live: [LiveTerminal]
    /// The addresses whose program exited or was killed. The server drops such a record a day after it ended.
    public let endedForGood: Set<String>

    public init(live: [LiveTerminal] = [], endedForGood: Set<String> = []) {
        self.live = live
        self.endedForGood = endedForGood
    }
}
