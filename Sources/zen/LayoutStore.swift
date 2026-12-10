import ControlProtocol
import Foundation
import LayoutKit
import ServerKit

// A machine's layout document as zen changes it with no app: a versioned write, reread and written again when another
// writer moved the document first.
struct LayoutStore {
    let read: () async throws -> ServerDocument
    let write: (Data, UInt64) async throws -> Void

    static func on(_ machine: String?, _ connection: ServerConnection) -> LayoutStore {
        LayoutStore(
            read: { try await connection.document(named: LayoutDocument.name, on: machine) },
            write: { json, version in
                _ = try await connection.setDocument(
                    named: LayoutDocument.name, json: json, version: version, on: machine)
            })
    }

    static func newer(_ schema: Int) -> ZenFailure {
        ServerLayout.failure(
            .refused, "A newer ZenTerm wrote this layout, at schema \(schema), so this zen can't change it.")
    }

    func change(gone: String, _ change: (LayoutDocument) throws -> LayoutDocument?) async throws {
        for attempt in 0...LayoutDocument.writeRetries {
            let stored = try await read()
            let document: LayoutDocument
            do {
                document = try LayoutDocument.decode(stored.json ?? Data())
            } catch LayoutDocument.Unreadable.newer(let schema) {
                throw Self.newer(schema)
            }
            guard let changed = try change(document) else { throw ServerLayout.failure(.notFound, gone) }
            do {
                return try await write(try changed.encoded(), stored.version)
            } catch ServerError.refused(kind: "conflict", _, _) where attempt < LayoutDocument.writeRetries {
                continue
            }
        }
    }
}
