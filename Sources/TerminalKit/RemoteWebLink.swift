import Foundation

/// A web link clicked in a pane on another machine. A loopback `url` names a port on `machine`, not on this Mac.
public struct RemoteWebLink: Equatable, Sendable {
    public let url: URL
    public let machine: String

    public init(url: URL, machine: String) {
        self.url = url
        self.machine = machine
    }
}
