import Foundation
import ServerKit

extension TerminalServer {
    /// The URL that serves `folder` over http on this Mac's 127.0.0.1 through `folder.serve`, ending in `/`. Throws
    /// when the server cannot be reached or refuses the folder, such as one that does not exist.
    public nonisolated func serveFolder(_ folder: URL) async throws -> URL {
        try await connection.connect()
        return try await connection.serveFolder(folder.path, on: nil)
    }

    /// Waits through `folder.watch` for the files of a served `folder` to change from `since`, up to `timeout` seconds,
    /// and answers its stamp and whether it changed. Throws once the folder is no longer served.
    public nonisolated func watchFolder(_ folder: URL, since: String?, timeout: TimeInterval) async throws
        -> (stamp: String, changed: Bool)
    {
        try await connection.connect()
        return try await connection.watchFolder(folder.path, on: nil, since: since, timeout: timeout)
    }

    /// Stops serving `folder` through `folder.stop`, closing its port. Throws when the server cannot be reached.
    public nonisolated func stopServing(_ folder: URL) async throws {
        try await connection.connect()
        try await connection.stopServing(folder.path, on: nil)
    }
}
