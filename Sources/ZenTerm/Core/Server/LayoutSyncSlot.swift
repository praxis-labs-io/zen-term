import Foundation
import LayoutKit
import TerminalKit

// The layout document on its server, and the write that merges this Mac's change onto another writer's on a conflict.
final class LayoutSyncSlot {
    enum Refusal: Error, Equatable {
        case newerSchema(Int)
    }

    // What a restore read and showed, so a write another Mac made since merges instead of being written over.
    nonisolated struct Seed: Sendable {
        let document: LayoutDocument
        let version: UInt64?
        // The part of the document this Mac showed, so a workspace it hid never reads as this Mac's removal.
        let shown: LayoutDocument
        // Read from the server this session, never a copy kept from an earlier one.
        let isRead: Bool

        init(document: LayoutDocument, version: UInt64?, shown: LayoutDocument? = nil, isRead: Bool = false) {
            self.document = document
            self.version = version
            self.shown = shown ?? document
            self.isRead = isRead
        }
    }

    private static let pageSessionStateBudget = 4 << 20

    private let read: () async throws -> StoredDocument
    private let write: (Data, UInt64) async throws -> UInt64
    private let encode: (LayoutDocument) async throws -> Data
    private let onStored: (Data, UInt64) -> Void
    private(set) var version: UInt64?
    private(set) var stored: LayoutDocument?
    // The stored copy came from a read or a write this session, so what it lacks is gone from the server.
    private(set) var isCurrent = false
    // A version heard of but not yet read or written, `.max` when a change may have been missed.
    private var awaited: UInt64?
    var isCaughtUp: Bool { awaited == nil }
    // This Mac's capture, never the merge, so a change the app does not show yet never reads as this Mac's removal.
    private var base: LayoutDocument?
    private var isSaving = false
    private var saves = 0
    private var refreshes = 0
    // A change heard while a write was out, reread once that write lands unless the write is newer.
    private var rereadAfterSave: UInt64?
    // Its machine left the server's list, so a write could reach whichever machine takes the name next.
    private var isRetired = false

    init(
        seed: Seed? = nil, read: @escaping () async throws -> StoredDocument,
        write: @escaping (Data, UInt64) async throws -> UInt64,
        onStored: @escaping (Data, UInt64) -> Void = { _, _ in },
        encode: @escaping (LayoutDocument) async throws -> Data = { try await LayoutSyncSlot.encoded($0) }
    ) {
        self.read = read
        self.write = write
        self.encode = encode
        self.onStored = onStored
        version = seed?.version
        stored = seed?.version == nil ? nil : seed?.document
        isCurrent = stored != nil && seed?.isRead == true
        base = seed?.shown
    }

    func save(_ capture: LayoutDocument) async throws {
        isSaving = true
        defer { isSaving = false }
        if version == nil { try await reread() }
        for attempt in 0...LayoutDocument.writeRetries {
            let document = await merging(capture).limitingPageSessionStateBytes(to: Self.pageSessionStateBudget)
            guard !isRetired else { throw CancellationError() }
            do {
                let (saved, json, written) = try await writeLayout(document)
                version = written
                stored = saved
                isCurrent = true
                if awaited.map({ $0 != .max && $0 <= written }) == true { awaited = nil }
                base = capture
                saves += 1
                if !isRetired { onStored(json, written) }
                if let heard = rereadAfterSave, heard > written { try await rereadKeepingOnlyARefusal() }
                return
            } catch let conflict as DocumentConflict {
                version = nil
                if attempt == LayoutDocument.writeRetries { throw conflict }
                try await reread()
            }
        }
    }

    private func writeLayout(_ document: LayoutDocument) async throws -> (LayoutDocument, Data, UInt64) {
        let json = try await encode(document)
        guard !isRetired else { throw CancellationError() }
        do {
            let version = try await write(json, self.version ?? 0)
            return (document, json, version)
        } catch let error as DocumentTooLarge {
            let layout = document.withoutPageSessionStates
            guard layout != document else { throw error }
            let json = try await encode(layout)
            guard !isRetired else { throw CancellationError() }
            let version = try await write(json, self.version ?? 0)
            return (layout, json, version)
        }
    }

    // A write in flight rereads on its own conflict, and a write or a later read that lands during the read is newer.
    // True when the reread changed the stored copy.
    @discardableResult
    func refresh(above heard: UInt64? = nil) async throws -> Bool {
        guard !isRetired else { return false }
        awaited = max(awaited ?? 0, heard ?? .max)
        guard !isSaving else {
            rereadAfterSave = max(rereadAfterSave ?? 0, heard ?? .max)
            return false
        }
        refreshes += 1
        let (savesBefore, refresh) = (saves, refreshes)
        return try await reread { [weak self] in
            self?.isSaving == false && self?.saves == savesBefore && self?.refreshes == refresh
                && self?.isRetired == false
        }
    }

    // The app now shows the stored copy, so a later merge reads only what changes after this as this Mac's.
    func shown(_ capture: LayoutDocument) {
        base = capture
    }

    func retire() {
        isRetired = true
    }

    private func merging(_ capture: LayoutDocument) async -> LayoutDocument {
        guard let stored, let base, stored != base else { return capture }
        return await Self.merged(base: base, mine: capture, stored: stored)
    }

    @concurrent
    private static func merged(base: LayoutDocument, mine: LayoutDocument, stored: LayoutDocument) async
        -> LayoutDocument
    {
        LayoutMerge.merged(base: base, mine: mine, stored: stored.keepingPageParents(from: mine))
    }

    // The write already landed, so only a newer document stops the save; a failed read is retried by the next event.
    private func rereadKeepingOnlyARefusal() async throws {
        do {
            try await reread()
        } catch let refusal as Refusal {
            throw refusal
        } catch {
            return
        }
    }

    @discardableResult
    private func reread(stillCurrent: () -> Bool = { true }) async throws -> Bool {
        rereadAfterSave = nil
        let document = try await read()
        let decoded = await Self.decoded(document.json)
        guard stillCurrent() else { return false }
        let before = stored
        switch decoded {
        case .document(let layout)?: stored = layout
        case .newer(let schema)?:
            isCurrent = false
            throw Refusal.newerSchema(schema)
        case .unreadable?, nil: stored = nil
        }
        version = document.version
        isCurrent = if case .unreadable? = decoded { false } else { true }
        if awaited.map({ $0 == .max || $0 <= document.version }) == true { awaited = nil }
        if base == nil { base = stored ?? LayoutDocument(workspaces: []) }
        if let json = document.json, stored != nil, !isRetired { onStored(json, document.version) }
        return stored != before
    }

    @concurrent
    static func encoded(_ document: LayoutDocument) async throws -> Data {
        try document.encoded()
    }

    @concurrent
    private static func decoded(_ json: Data?) async -> LayoutDocument.Read? {
        json.map(LayoutDocument.read)
    }
}
