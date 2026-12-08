import Foundation
import ServerKit

/// A document some writer, this app included, moved to `version`. It carries no value, so a reader rereads it.
public struct DocumentChange: Equatable, Sendable {
    public let name: String
    /// The added machine whose document it is, or nil for this machine's.
    public let machine: String?
    public let version: UInt64

    public init(name: String, machine: String?, version: UInt64) {
        self.name = name
        self.machine = machine
        self.version = version
    }

    init(_ server: ServerDocumentChange) {
        self.init(name: server.name, machine: server.machine, version: server.version)
    }
}
