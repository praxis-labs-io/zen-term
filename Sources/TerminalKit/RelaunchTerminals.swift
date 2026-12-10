import Foundation

/// One listing of a session's terminals, as a relaunch reads it.
public struct RelaunchTerminals: Equatable, Sendable {
    public let live: [LiveTerminal]
    /// The live terminals on the machines the server added, by their current addresses.
    public let elsewhere: [LiveTerminal]
    /// The addresses whose program exited or was killed. The server drops such a record a day after it ended.
    public let endedForGood: Set<String>
    /// The id of the server's state store the listing came from.
    public let core: String?
    /// The machines the server added, by their current names, or nil when it could not list them.
    public let machines: [Machine]?

    public init(
        live: [LiveTerminal] = [], elsewhere: [LiveTerminal] = [], endedForGood: Set<String> = [],
        core: String? = nil, machines: [Machine]? = nil
    ) {
        self.live = live
        self.elsewhere = elsewhere
        self.endedForGood = endedForGood
        self.core = core
        self.machines = machines
    }
}
