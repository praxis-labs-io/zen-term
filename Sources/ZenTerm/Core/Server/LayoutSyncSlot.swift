import Foundation
import TerminalKit

// The layout document on its server, and the write that merges this Mac's change onto another writer's on a conflict.
final class LayoutSyncSlot {
    static let mergeAttempts = 5

    enum Refusal: Error, Equatable {
        case newerSchema(Int)
    }

    // What a restore read and showed, so a write another Mac made since merges instead of being written over.
    nonisolated struct Seed: Sendable {
        let document: LayoutDocument
        let version: UInt64?
        // The part of the document this Mac showed, so a workspace it hid never reads as this Mac's removal.
        let shown: LayoutDocument

        init(document: LayoutDocument, version: UInt64?, shown: LayoutDocument? = nil) {
            self.document = document
            self.version = version
            self.shown = shown ?? document
        }
    }

    private let read: () async throws -> StoredDocument
    private let write: (Data, UInt64) async throws -> UInt64
    private let onStored: (Data, UInt64) -> Void
    private(set) var version: UInt64?
    private(set) var stored: LayoutDocument?
    // This Mac's capture, never the merge, so a change the app does not show yet never reads as this Mac's removal.
    private var base: LayoutDocument?
    private var isSaving = false
    private var saves = 0

    init(
        seed: Seed? = nil, read: @escaping () async throws -> StoredDocument,
        write: @escaping (Data, UInt64) async throws -> UInt64, onStored: @escaping (Data, UInt64) -> Void = { _, _ in }
    ) {
        self.read = read
        self.write = write
        self.onStored = onStored
        version = seed?.version
        stored = seed?.version == nil ? nil : seed?.document
        base = seed?.shown
    }

    func save(_ capture: LayoutDocument) async throws {
        isSaving = true
        defer { isSaving = false }
        if version == nil { try await reread() }
        for attempt in 0...Self.mergeAttempts {
            let document = merging(capture)
            let json = try await Self.encoded(document)
            do {
                let written = try await write(json, version ?? 0)
                version = written
                stored = document
                base = capture
                saves += 1
                onStored(json, written)
                return
            } catch let conflict as DocumentConflict {
                version = nil
                if attempt == Self.mergeAttempts { throw conflict }
                try await reread()
            }
        }
    }

    // A write in flight rereads on its own conflict, and one that lands during the read is newer than it.
    func refresh() async throws {
        guard !isSaving else { return }
        let savesBefore = saves
        try await reread { [weak self] in self?.isSaving == false && self?.saves == savesBefore }
    }

    private func merging(_ capture: LayoutDocument) -> LayoutDocument {
        guard let stored, let base, stored != base else { return capture }
        return LayoutMerge.merged(base: base, mine: capture, stored: stored)
    }

    private func reread(stillCurrent: () -> Bool = { true }) async throws {
        let document = try await read()
        let decoded = await Self.decoded(document.json)
        guard stillCurrent() else { return }
        switch decoded {
        case .document(let layout)?: stored = layout
        case .newer(let schema)?: throw Refusal.newerSchema(schema)
        case .unreadable?, nil: stored = nil
        }
        version = document.version
        if base == nil { base = stored ?? LayoutDocument(workspaces: []) }
        if let json = document.json, stored != nil { onStored(json, document.version) }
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
