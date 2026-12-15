import Foundation
import ServerKit

extension TerminalServer {
    /// Why the server will not serve a folder.
    public enum FolderRefusal: Error, Equatable, Sendable {
        /// The folder does not exist.
        case missing
        /// The machine that holds the folder cannot be reached.
        case unreachable
    }

    /// The URL that serves `folder` over http through `folder.serve`, ending in `/`, on the 127.0.0.1 of `machine`, or
    /// of this Mac when nil. Throws `FolderRefusal` for a missing folder or a machine out of reach, and another error
    /// when the server cannot be reached or refuses it otherwise.
    public nonisolated func serveFolder(_ folder: URL, on machine: String? = nil) async throws -> URL {
        try await connection.connect()
        do {
            return try await connection.serveFolder(folder.path, on: machine)
        } catch ServerError.refused(kind: "not_found", _, _) {
            throw FolderRefusal.missing
        } catch ServerError.refused(kind: "unavailable", _, _) {
            throw FolderRefusal.unreachable
        }
    }

    /// Waits through `folder.watch` for the files of a `folder` served on `machine` (nil: this Mac) to change from
    /// `since`, up to `timeout` seconds, and answers its stamp and whether it changed. Throws once it is not served.
    public nonisolated func watchFolder(
        _ folder: URL, on machine: String? = nil, since: String?, timeout: TimeInterval
    ) async throws -> (stamp: String, changed: Bool) {
        try await connection.connect()
        return try await connection.watchFolder(folder.path, on: machine, since: since, timeout: timeout)
    }

    /// Stops serving `folder` on `machine` (nil: this Mac) through `folder.stop`, closing its port. Throws when the
    /// server cannot be reached.
    public nonisolated func stopServing(_ folder: URL, on machine: String? = nil) async throws {
        try await connection.connect()
        try await connection.stopServing(folder.path, on: machine)
    }
}
