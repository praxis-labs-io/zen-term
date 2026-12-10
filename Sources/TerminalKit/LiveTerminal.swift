import Foundation
import ServerKit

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

    /// Whether it runs on this machine rather than an added one, whose terminals the server addresses `machine/t7`.
    public var isOnThisMachine: Bool { TerminalAddress.machine(of: address) == nil }
}
