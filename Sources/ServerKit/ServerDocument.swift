import Foundation

/// A named JSON document the server stores, with the version a write must name.
public struct ServerDocument: Sendable, Equatable {
    /// The document's JSON, or nil when it was never written or was deleted.
    public let json: Data?
    /// Zero for a name never written.
    public let version: UInt64

    public init(json: Data?, version: UInt64) {
        self.json = json
        self.version = version
    }
}
