import Foundation

/// A file link clicked in a pane on another machine. `path` names the file on `machine`: absolute, under `~`, or
/// relative to that machine's home when the pane's folder is unknown.
public struct RemoteFileLink: Equatable, Sendable {
    public let path: String
    public let machine: String

    public init(path: String, machine: String) {
        self.path = path
        self.machine = machine
    }
}
