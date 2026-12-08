import Foundation
import TerminalKit

// The layout document on its server: the version a write goes at, the stored copy, and this Mac's layout as it last
// wrote it. A write another writer got ahead of rereads, merges this Mac's change onto theirs, and goes again.
final class LayoutSyncSlot {
    static let mergeAttempts = 5

    enum Refusal: Error, Equatable {
        case newerSchema(Int)
    }

    private let read: () async throws -> StoredDocument
    private let write: (Data, UInt64) async throws -> UInt64
    private(set) var version: UInt64?
    private(set) var stored: LayoutDocument?
    // This Mac's capture, never the merge: until the app shows another writer's change, a merge from the capture
    // keeps that change instead of taking its absence here for this Mac's removal.
    private var base: LayoutDocument?

    init(read: @escaping () async throws -> StoredDocument, write: @escaping (Data, UInt64) async throws -> UInt64) {
        self.read = read
        self.write = write
    }

    func save(_ capture: LayoutDocument) async throws {
        if version == nil { try await reread() }
        for attempt in 0...Self.mergeAttempts {
            let document = merging(capture)
            let json = try await Self.encoded(document)
            do {
                version = try await write(json, version ?? 0)
                stored = document
                base = capture
                return
            } catch let conflict as DocumentConflict {
                version = nil
                if attempt == Self.mergeAttempts { throw conflict }
                try await reread()
            }
        }
    }

    private func merging(_ capture: LayoutDocument) -> LayoutDocument {
        guard let stored, let base, stored != base else { return capture }
        return LayoutMerge.merged(base: base, mine: capture, stored: stored)
    }

    private func reread() async throws {
        let document = try await read()
        switch await Self.decoded(document.json) {
        case .document(let layout)?: stored = layout
        case .newer(let schema)?: throw Refusal.newerSchema(schema)
        case .unreadable?, nil: stored = nil
        }
        version = document.version
        if base == nil { base = stored }
    }

    @concurrent
    private static func encoded(_ document: LayoutDocument) async throws -> Data {
        try document.encoded()
    }

    @concurrent
    private static func decoded(_ json: Data?) async -> LayoutDocument.Read? {
        json.map(LayoutDocument.read)
    }
}
