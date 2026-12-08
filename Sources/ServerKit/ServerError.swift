import Foundation

/// Why a call to zen-server failed.
public enum ServerError: Error, Equatable, Sendable {
    /// The server speaks another protocol generation than this app.
    case unsupportedGeneration(app: UInt32, server: UInt32?)
    /// `hc connect` ended before the server answered hello; `detail` is what it printed.
    case launchFailed(detail: String)
    /// The connection dropped before the reply came.
    case disconnected
    /// The connection was closed by its owner.
    case closed
    /// The server gave no reply to `method` within `seconds`, so whether it took effect is unknown. A reply that comes
    /// later is dropped.
    case timedOut(method: String, seconds: TimeInterval)
    /// The request is over the protocol's 16 MiB frame limit.
    case oversized(bytes: Int)
    /// The server refused the call. `kind` is its stable error kind, such as `not_found` or `conflict`. `removed` marks a
    /// `not_found` terminal the server ran and then dropped, so its program ended.
    case refused(kind: String, message: String, removed: Bool = false)
    /// The server answered with something this client cannot read.
    case malformedReply(String)
    /// `hc server stop` failed; `detail` is what it printed.
    case stopFailed(detail: String)
    /// `hc <command>` could not run, failed or printed something unreadable; `detail` says which.
    case commandFailed(command: String, detail: String)
}

extension ServerError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .unsupportedGeneration(let app, let server):
            "zen-server speaks protocol generation \(server.map(String.init) ?? "unknown"), and this app speaks generation \(app)."
        case .launchFailed(let detail):
            "zen-server did not start: \(detail)"
        case .disconnected:
            "The connection to zen-server dropped."
        case .closed:
            "The connection to zen-server is closed."
        case .timedOut(let method, let seconds):
            "zen-server did not answer \(method) within \(Int(seconds)) seconds."
        case .oversized(let bytes):
            "The request is \(bytes) bytes, over zen-server's 16 MiB limit."
        case .refused(let kind, let message, _):
            "zen-server refused the call (\(kind)): \(message)"
        case .malformedReply(let detail):
            "zen-server sent a reply this app cannot read: \(detail)"
        case .stopFailed(let detail):
            "zen-server did not stop: \(detail)"
        case .commandFailed(let command, let detail):
            "zen-server's \(command) failed: \(detail)"
        }
    }
}
