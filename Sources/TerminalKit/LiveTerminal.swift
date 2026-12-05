import Foundation

/// A running zen-server terminal, as a relaunch finds it.
public struct LiveTerminal: Equatable, Sendable {
    public let address: String
    public let cwd: String
    public let labels: [String: String]

    public init(address: String, cwd: String, labels: [String: String]) {
        self.address = address
        self.cwd = cwd
        self.labels = labels
    }
}
