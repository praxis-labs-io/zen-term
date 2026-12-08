import Foundation
import TerminalKit

// The layout document's version on its server, and the write at that version. The last writer wins: a write another
// writer got ahead of rereads the version and goes again, once.
final class LayoutSyncSlot {
    private let readVersion: () async throws -> UInt64
    private let write: (Data, UInt64) async throws -> UInt64
    private(set) var version: UInt64?

    init(
        readVersion: @escaping () async throws -> UInt64, write: @escaping (Data, UInt64) async throws -> UInt64
    ) {
        self.readVersion = readVersion
        self.write = write
    }

    func save(_ json: Data) async throws {
        for attempt in 1...2 {
            let known: UInt64
            if let version {
                known = version
            } else {
                known = try await readVersion()
            }
            do {
                version = try await write(json, known)
                return
            } catch let conflict as DocumentConflict {
                version = nil
                if attempt == 2 { throw conflict }
            }
        }
    }
}
