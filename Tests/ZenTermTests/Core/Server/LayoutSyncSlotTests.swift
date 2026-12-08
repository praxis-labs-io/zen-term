import Foundation
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct LayoutSyncSlotTests {
    private final class Server {
        var stored: UInt64 = 0
        var conflicts = 0
        var reads = 0
        var writes: [UInt64] = []

        func slot() -> LayoutSyncSlot {
            let conflict = DocumentConflict(name: LayoutDocument.name, machine: nil)
            return LayoutSyncSlot(
                readVersion: {
                    self.reads += 1
                    return self.stored
                },
                write: { _, version in
                    self.writes.append(version)
                    if self.conflicts > 0 {
                        self.conflicts -= 1
                        self.stored += 1
                        throw conflict
                    }
                    guard version == self.stored else { throw conflict }
                    self.stored += 1
                    return self.stored
                })
        }
    }

    private let json = Data("{}".utf8)

    @Test func theFirstWriteReadsTheVersion_andLaterWritesUseTheOneItReturned() async throws {
        let server = Server()
        server.stored = 4
        let slot = server.slot()

        try await slot.save(json)
        try await slot.save(json)

        #expect(server.reads == 1)
        #expect(server.writes == [4, 5])
        #expect(slot.version == 6)
    }

    @Test func aConflictRereadsTheVersion_andWritesOnceMore() async throws {
        let server = Server()
        let slot = server.slot()
        try await slot.save(json)
        server.conflicts = 1

        try await slot.save(json)

        #expect(server.reads == 2)
        #expect(server.writes == [0, 1, 2])
        #expect(slot.version == 3)
    }

    @Test func aSecondConflictGivesUp_andTheNextWriteRereads() async throws {
        let server = Server()
        let slot = server.slot()
        server.conflicts = 2

        await #expect(throws: DocumentConflict.self) { try await slot.save(json) }
        #expect(server.writes == [0, 1])
        #expect(slot.version == nil)

        try await slot.save(json)
        #expect(server.reads == 3)
        #expect(server.writes == [0, 1, 2])
    }
}
