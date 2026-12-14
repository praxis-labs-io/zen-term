import Foundation
import LayoutKit
import TerminalKit
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct LayoutSyncSlotTests {
    private final class Server {
        var json: Data?
        var version: UInt64 = 0
        var reads = 0
        var writes: [UInt64] = []
        // Runs before each write lands, as another writer getting there first.
        var otherWriter: (() throws -> Void)?

        var document: LayoutDocument? { json.flatMap { try? LayoutDocument.decode($0) } }

        func store(_ document: LayoutDocument) throws {
            json = try document.encoded()
            version += 1
        }

        func slot() -> LayoutSyncSlot {
            LayoutSyncSlot(
                read: {
                    self.reads += 1
                    return StoredDocument(json: self.json, version: self.version)
                },
                write: { json, version in
                    self.writes.append(version)
                    try self.otherWriter?()
                    guard version == self.version else {
                        throw DocumentConflict(name: LayoutDocument.name, machine: nil)
                    }
                    self.json = json
                    self.version += 1
                    return self.version
                })
        }
    }

    private static func workspace(_ folder: String) -> LayoutDocument.Workspace {
        LayoutDocument.Workspace(
            key: UUID(), folder: folder, configured: false, name: nil, pinnedName: nil, worktree: nil,
            tabs: [
                LayoutDocument.Tab(
                    key: UUID(), name: nil, panes: .leaf(LayoutDocument.Terminal(cwd: folder)),
                    drawers: LayoutDocument.Drawers(), floats: [], recipe: nil)
            ])
    }

    private let a = workspace("/a")
    private let b = workspace("/b")
    private let c = workspace("/c")

    @Test func oversizedPageStatesKeepTheLayoutWritable() async throws {
        var workspace = a
        let page = LayoutDocument.Page(url: "https://example.com", token: 3, sessionState: Data(count: 3 << 20))
        let other = LayoutDocument.Page(url: page.url, token: 4, sessionState: page.sessionState)
        workspace.tabs[0].panes = .split(
            axis: .vertical, ratio: 0.5, a: .leaf(.init(cwd: "/a", page: page)),
            b: .leaf(.init(cwd: "/a", page: other)))
        let layout = LayoutDocument(workspaces: [workspace, b])
        let server = Server()

        try await server.slot().save(layout)

        #expect(server.document?.workspaces.count == 2)
        let saved = server.document?.workspaces.first?.tabs.first?.panes.terminals.compactMap(\.page)
        #expect(saved?.map(\.token) == [3, 4])
        #expect(saved?.map { $0.sessionState?.count } == [3 << 20, nil])
    }

    @Test func aTransportLimitRetriesWithoutPageStates() async throws {
        var workspace = a
        let page = LayoutDocument.Page(url: "https://example.com", token: 3, sessionState: Data([1]))
        workspace.tabs[0].panes = .leaf(.init(cwd: "/a", page: page))
        let layout = LayoutDocument(workspaces: [workspace])
        let server = Server()
        server.otherWriter = {
            server.otherWriter = nil
            throw DocumentTooLarge(bytes: 17 << 20)
        }

        try await server.slot().save(layout)

        #expect(server.writes == [0, 0])
        #expect(server.document == layout.withoutPageSessionStates)
    }

    @Test func theFirstWriteReadsTheStoredCopy_andLaterWritesUseTheVersionItReturned() async throws {
        let server = Server()
        try server.store(LayoutDocument(workspaces: [a]))
        let slot = server.slot()

        try await slot.save(LayoutDocument(workspaces: [a]))
        try await slot.save(LayoutDocument(workspaces: [a, b]))

        #expect(server.reads == 1)
        #expect(server.writes == [1, 2])
        #expect(slot.version == 3)
        #expect(server.document == LayoutDocument(workspaces: [a, b]))
    }

    @Test func aConflictRereads_andWritesThisMacsChangeMergedOntoTheOtherWriters() async throws {
        let server = Server()
        let slot = server.slot()
        try await slot.save(LayoutDocument(workspaces: [a]))
        let theirs = LayoutDocument(workspaces: [a, c])
        server.otherWriter = {
            server.otherWriter = nil
            try server.store(theirs)
        }

        try await slot.save(LayoutDocument(workspaces: [b, a]))

        #expect(server.reads == 2)
        #expect(server.writes == [0, 1, 2])
        #expect(server.document == LayoutDocument(workspaces: [b, a, c]))
        #expect(slot.stored == server.document)
        #expect(slot.version == 3)
    }

    @Test func aWriteAfterAMergeKeepsTheOtherWritersChange_whichThisMacDoesNotShow() async throws {
        let server = Server()
        let slot = server.slot()
        try await slot.save(LayoutDocument(workspaces: [a]))
        server.otherWriter = {
            server.otherWriter = nil
            try server.store(LayoutDocument(workspaces: [a, c]))
        }
        try await slot.save(LayoutDocument(workspaces: [a, b]))

        try await slot.save(LayoutDocument(workspaces: [b]))

        #expect(server.document == LayoutDocument(workspaces: [b, c]))
    }

    @Test func conflictsPastTheLastMergeGiveUp_andTheNextWriteRereads() async throws {
        let server = Server()
        let slot = server.slot()
        server.otherWriter = { try server.store(LayoutDocument(workspaces: [self.c])) }

        await #expect(throws: DocumentConflict.self) { try await slot.save(LayoutDocument(workspaces: [a])) }
        #expect(server.writes.count == LayoutDocument.writeRetries + 1)
        #expect(server.reads == LayoutDocument.writeRetries + 1)
        #expect(slot.version == nil)

        server.otherWriter = nil
        try await slot.save(LayoutDocument(workspaces: [a]))
        #expect(server.reads == LayoutDocument.writeRetries + 2)
        #expect(server.document == LayoutDocument(workspaces: [a, c]))
    }

    @Test func aRereadThatFindsANewerSchemaNeverWrites() async throws {
        let server = Server()
        server.json = Data(#"{"schema":\#(LayoutDocument.currentSchema + 1),"workspaces":[]}"#.utf8)
        server.version = 4
        let slot = server.slot()

        await #expect(throws: LayoutSyncSlot.Refusal.newerSchema(LayoutDocument.currentSchema + 1)) {
            try await slot.save(LayoutDocument(workspaces: [a]))
        }
        #expect(server.writes.isEmpty)
    }

    @Test func aSeededSlotWritesAtTheVersionItsRestoreRead_soAWriteSinceThenMerges() async throws {
        let server = Server()
        try server.store(LayoutDocument(workspaces: [a]))
        let read = try #require(server.document)
        try server.store(LayoutDocument(workspaces: [a, b]))
        let slot = LayoutSyncSlot(
            seed: LayoutSyncSlot.Seed(document: read, version: 1),
            read: { StoredDocument(json: server.json, version: server.version) },
            write: { json, version in
                guard version == server.version else { throw DocumentConflict(name: LayoutDocument.name, machine: nil) }
                server.json = json
                server.version += 1
                return server.version
            })

        try await slot.save(LayoutDocument(workspaces: [a, c]))

        #expect(server.document?.workspaces.map(\.key) == [a.key, c.key, b.key])
    }

    @Test func aRereadThatASaveOvertookIsDropped() async throws {
        let server = Server()
        try server.store(LayoutDocument(workspaces: [a]))
        var slot: LayoutSyncSlot?
        var overtaken = false
        let made = LayoutSyncSlot(
            read: {
                let snapshot = StoredDocument(json: server.json, version: server.version)
                if !overtaken, let slot {
                    overtaken = true
                    try await slot.save(LayoutDocument(workspaces: [a, b]))
                }
                return snapshot
            },
            write: { json, version in
                guard version == server.version else { throw DocumentConflict(name: LayoutDocument.name, machine: nil) }
                server.json = json
                server.version += 1
                return server.version
            })
        slot = made
        try await made.save(LayoutDocument(workspaces: [a]))
        overtaken = false

        try await made.refresh()

        #expect(made.version == server.version)
        #expect(made.stored?.workspaces.map(\.key) == [a.key, b.key])
    }

    @Test func anOlderRereadThatLandsAfterANewerOneIsDropped() async throws {
        let server = Server()
        try server.store(LayoutDocument(workspaces: [a]))
        let (held, release) = AsyncStream.makeStream(of: Void.self)
        var reads = 0
        var kept: [UInt64] = []
        let slot = LayoutSyncSlot(
            read: {
                reads += 1
                let snapshot = StoredDocument(json: server.json, version: server.version)
                if reads == 1 {
                    for await _ in held {}
                }
                return snapshot
            },
            write: { _, version in version },
            onStored: { _, version in kept.append(version) })
        let older = Task { try await slot.refresh() }
        while reads == 0 { await Task.yield() }
        try server.store(LayoutDocument(workspaces: [a, b]))

        try await slot.refresh()
        release.finish()
        _ = try await older.value

        #expect(slot.version == 2)
        #expect(slot.stored?.workspaces.map(\.key) == [a.key, b.key])
        #expect(kept == [2])
    }

    @Test func aChangeHeardDuringAWriteIsRereadOnceTheWriteLands() async throws {
        let server = Server()
        try server.store(LayoutDocument(workspaces: [a]))
        var slot: LayoutSyncSlot?
        var heard: UInt64 = 0
        var kept: [UInt64] = []
        let made = LayoutSyncSlot(
            read: { StoredDocument(json: server.json, version: server.version) },
            write: { json, version in
                guard version == server.version else { throw DocumentConflict(name: LayoutDocument.name, machine: nil) }
                server.json = json
                server.version += 1
                let mine = server.version
                if heard > 0 {
                    try server.store(LayoutDocument(workspaces: [a, b, c]))
                    try await slot?.refresh(above: heard)
                }
                return mine
            },
            onStored: { _, version in kept.append(version) })
        slot = made
        try await made.save(LayoutDocument(workspaces: [a]))
        heard = 4

        try await made.save(LayoutDocument(workspaces: [a, b]))

        #expect(made.version == 4)
        #expect(made.stored?.workspaces.map(\.key) == [a.key, b.key, c.key])
        #expect(kept.last == 4)
    }

    @Test func aChangeHeardDuringAWriteThatTheWriteCoversIsNotReread() async throws {
        let server = Server()
        try server.store(LayoutDocument(workspaces: [a]))
        var slot: LayoutSyncSlot?
        var reads = 0
        let made = LayoutSyncSlot(
            read: {
                reads += 1
                return StoredDocument(json: server.json, version: server.version)
            },
            write: { json, _ in
                server.json = json
                server.version += 1
                try await slot?.refresh(above: server.version)
                return server.version
            },
            onStored: { _, _ in })
        slot = made
        try await made.save(LayoutDocument(workspaces: [a]))
        let readsBefore = reads

        try await made.save(LayoutDocument(workspaces: [a, b]))

        #expect(reads == readsBefore)
    }

    @Test func aSlotRetiredWhileItsWriteEncodesNeverWrites() async throws {
        let server = Server()
        try server.store(LayoutDocument(workspaces: [a]))
        let (released, release) = AsyncStream<Void>.makeStream()
        var encoding = false
        let slot = LayoutSyncSlot(
            seed: LayoutSyncSlot.Seed(document: LayoutDocument(workspaces: [a]), version: server.version),
            read: { StoredDocument(json: server.json, version: server.version) },
            write: { _, version in
                server.writes.append(version)
                return version + 1
            },
            encode: { document in
                encoding = true
                for await _ in released { break }
                return try document.encoded()
            })

        let saving = Task { try await slot.save(LayoutDocument(workspaces: [a, b])) }
        while !encoding { await Task.yield() }
        slot.retire()
        release.yield()

        await #expect(throws: CancellationError.self) { try await saving.value }
        #expect(server.writes.isEmpty)
    }
}
