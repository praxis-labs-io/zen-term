import Foundation
import LayoutKit
import TerminalKit

@testable import ZenTerm

// One machine's layout document as its server keeps it: a write at any version but the stored one conflicts.
final class FakeLayoutDocumentServer {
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
