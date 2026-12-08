import Foundation

/// A document some writer moved to `version`. The event holds no value, so a reader rereads the document.
public struct ServerDocumentChange: Sendable, Equatable {
    public let name: String
    /// The added machine whose document it is, or nil for this server's own.
    public let machine: String?
    public let version: UInt64

    public init(name: String, machine: String?, version: UInt64) {
        self.name = name
        self.machine = machine
        self.version = version
    }

    init?(_ params: [String: Any]) {
        let data = params["data"] as? [String: Any]
        guard let name = data?["name"] as? String, let version = (data?["version"] as? NSNumber)?.uint64Value
        else { return nil }
        self.init(name: name, machine: params["machine"] as? String, version: version)
    }
}
