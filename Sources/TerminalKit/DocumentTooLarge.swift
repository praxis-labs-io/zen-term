import Foundation

/// A document write exceeded the server's frame limit. Nothing was written.
public struct DocumentTooLarge: LocalizedError, Equatable {
    public let bytes: Int

    public init(bytes: Int) {
        self.bytes = bytes
    }

    public var errorDescription: String? {
        "The document request is \(bytes) bytes, over the server's frame limit."
    }
}
