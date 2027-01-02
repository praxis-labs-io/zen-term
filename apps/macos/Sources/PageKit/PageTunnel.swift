import Foundation

/// How a page on another machine reaches that machine's loopback ports from this Mac.
@MainActor
public protocol PageTunnel: AnyObject {
    /// The machine whose loopback ports the tunnel reaches, as this Mac's server names it.
    var machine: String { get }
    /// This Mac's URL for `url`, a loopback URL on the page's machine, once a forward carries it. Throws why not.
    func open(_ url: URL) async throws -> URL
    /// The page's machine's URL for `url`, a URL this Mac loads, or `url` itself when no forward carries it.
    func remote(_ url: URL) -> URL
    /// Whether `url` is this Mac's end of a forward the tunnel opened, so it loads as it is.
    func carries(_ url: URL) -> Bool
    /// Ends what the tunnel opened for its page, which is gone.
    func close()
}
