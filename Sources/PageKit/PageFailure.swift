import Foundation

/// Why the page's last load failed.
public struct PageFailure: Equatable, Sendable {
    /// The address that failed, as `PageSurface.url` reads it. Nil when the load named none.
    public let url: URL?
    /// The URL loading error's code. Nil for a failure of ZenTerm's own, such as a forward or a served folder.
    public let code: URLError.Code?
    /// Why it failed, as `zen` reports it.
    public let message: String

    public init(url: URL?, code: URLError.Code?, message: String) {
        self.url = url
        self.code = code
        self.message = message
    }
}
