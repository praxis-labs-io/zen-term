import ControlProtocol
import Foundation
import LayoutKit
import ServerKit

// A tab or workspace rename while no app answers: a versioned write of the one name to the layout document that holds
// it, reread and written again when another writer moved the document first.
enum ServerRename {
    struct Store {
        let read: () async throws -> ServerDocument
        let write: (Data, UInt64) async throws -> Void
    }

    static func tab(_ address: String?, to title: String, through server: MachineServer) async throws(ZenFailure) {
        try await server.call { connection in
            let place = try await ServerLayout.read(connection, caller: server.caller).tab(address)
            try await write(to: store(place.machine, connection), gone: "That tab is gone.") {
                $0.renamingTab(place.tab.key, to: title)
            }
        }
    }

    static func workspace(_ address: String?, to title: String, through server: MachineServer) async throws(ZenFailure)
    {
        try await server.call { connection in
            let place = try await ServerLayout.read(connection, caller: server.caller).workspace(address)
            try await write(to: store(place.machine, connection), gone: "That workspace is gone.") {
                $0.renamingWorkspace(place.workspace.key, to: title)
            }
        }
    }

    static func write(to store: Store, gone: String, _ change: (LayoutDocument) -> LayoutDocument?) async throws {
        for attempt in 0...LayoutDocument.writeRetries {
            let stored = try await store.read()
            let document: LayoutDocument
            do {
                document = try LayoutDocument.decode(stored.json ?? Data())
            } catch LayoutDocument.Unreadable.newer(let schema) {
                throw ServerLayout.failure(
                    .refused, "A newer ZenTerm wrote this layout, at schema \(schema), so this zen can't change it.")
            }
            guard let changed = change(document) else { throw ServerLayout.failure(.notFound, gone) }
            do {
                return try await store.write(try changed.encoded(), stored.version)
            } catch ServerError.refused(kind: "conflict", _, _) where attempt < LayoutDocument.writeRetries {
                continue
            }
        }
    }

    private static func store(_ machine: String?, _ connection: ServerConnection) -> Store {
        Store(
            read: { try await connection.document(named: LayoutDocument.name, on: machine) },
            write: { json, version in
                _ = try await connection.setDocument(
                    named: LayoutDocument.name, json: json, version: version, on: machine)
            })
    }
}
