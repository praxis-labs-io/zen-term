import Foundation

/// How a load ended.
public struct PageLoad: Sendable, Equatable {
    public let url: String?
    public let title: String
    /// The HTTP status of the main document shown, nil for one not loaded over http.
    public let status: Int?
    /// Nil when the page loaded, else why it failed or that it was still loading at the deadline.
    public let error: String?
}
