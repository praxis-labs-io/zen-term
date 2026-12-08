import Foundation

/// A document as the server stores it, with the version a write over it must name.
public struct StoredDocument: Equatable, Sendable {
    /// Nil when it was never written or was deleted.
    public let json: Data?
    /// Zero for a name never written.
    public let version: UInt64

    public init(json: Data?, version: UInt64) {
        self.json = json
        self.version = version
    }
}
