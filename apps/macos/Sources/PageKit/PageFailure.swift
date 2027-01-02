import Foundation

/// Why the page's last load failed.
public struct PageFailure: Equatable, Sendable {
    /// What a page opened from a file could not reach.
    public enum Missing: Equatable, Sendable {
        /// The file is not in its folder.
        case file
        /// The file's folder is not there.
        case folder
        /// The named machine that holds the file cannot be reached.
        case machine(String)
    }

    /// The address that failed, as `PageSurface.url` reads it. Nil when the load named none.
    public let url: URL?
    /// The URL loading error's code. Nil for a failure of ZenTerm's own, such as a forward or a served folder.
    public let code: URLError.Code?
    /// Why it failed, as `zen` reports it.
    public let message: String
    /// What a page opened from a file could not reach, nil for any other failure.
    public let missing: Missing?

    public init(url: URL?, code: URLError.Code?, message: String, missing: Missing? = nil) {
        self.url = url
        self.code = code
        self.message = message
        self.missing = missing
    }
}
