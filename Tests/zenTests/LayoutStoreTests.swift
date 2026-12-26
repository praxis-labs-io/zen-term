import ControlProtocol
import LayoutKit
import ServerKit
import XCTest

@testable import zen

final class LayoutStoreTests: XCTestCase {
    private actor Stored {
        var document: LayoutDocument
        var version: UInt64 = 1
        var conflicts: Int
        var writes = 0
        let otherWriter: (LayoutDocument) -> LayoutDocument

        init(_ document: LayoutDocument, conflicts: Int, otherWriter: @escaping (LayoutDocument) -> LayoutDocument) {
            self.document = document
            self.conflicts = conflicts
            self.otherWriter = otherWriter
        }

        func read() throws -> ServerDocument { ServerDocument(json: try document.encoded(), version: version) }

        func write(_ json: Data, _ at: UInt64) throws {
            writes += 1
            if conflicts > 0 {
                conflicts -= 1
                document = otherWriter(document)
                version += 1
                throw ServerError.refused(kind: "conflict", message: "stale")
            }
            XCTAssertEqual(at, version)
            document = try LayoutDocument.decode(json)
            version += 1
        }
    }

    private func tab(_ name: String?) -> LayoutDocument.Tab {
        LayoutDocument.Tab(
            key: UUID(), name: name, panes: .leaf(LayoutDocument.Terminal(cwd: "/src")),
            drawers: LayoutDocument.Drawers(), floats: [])
    }

    private func document(_ tabs: [LayoutDocument.Tab]) -> LayoutDocument {
        LayoutDocument(workspaces: [
            LayoutDocument.Workspace(
                key: UUID(), folder: "/src", configured: false, name: "src", pinnedName: nil, worktree: nil, tabs: tabs)
        ])
    }

    private func store(_ stored: Stored) -> LayoutStore {
        LayoutStore(read: { try await stored.read() }, write: { try await stored.write($0, $1) })
    }

    func test_aLostRace_rereadsAndWritesOnlyTheName_keepingTheOtherWritersChange() async throws {
        let renamed = tab("old")
        let added = tab("theirs")
        let stored = Stored(document([renamed]), conflicts: 2) { document in
            var workspace = document.workspaces[0]
            if !workspace.tabs.contains(where: { $0.key == added.key }) { workspace.tabs.append(added) }
            return LayoutDocument(workspaces: [workspace])
        }

        try await store(stored).change(gone: "gone") { $0.renamingTab(renamed.key, to: "mine") }

        let tabs = await stored.document.workspaces[0].tabs
        XCTAssertEqual(tabs.map(\.name), ["mine", "theirs"])
        let writes = await stored.writes
        XCTAssertEqual(writes, 3)
    }

    func test_aRaceLostEveryTime_givesUpAfterItsRetries() async throws {
        let renamed = tab("old")
        let stored = Stored(document([renamed]), conflicts: .max) { $0 }

        do {
            try await store(stored).change(gone: "gone") { $0.renamingTab(renamed.key, to: "mine") }
            XCTFail("a write that never lands must fail")
        } catch ServerError.refused(kind: "conflict", _, _) {}
        let writes = await stored.writes
        XCTAssertEqual(writes, LayoutDocument.writeRetries + 1)
    }

    func test_aTabAnotherWriterRemoved_isGone() async throws {
        let stored = Stored(document([tab(nil)]), conflicts: 0) { $0 }

        do {
            try await store(stored).change(gone: "That tab is gone.") {
                $0.renamingTab(UUID(), to: "x")
            }
            XCTFail("a rename of a missing tab must fail")
        } catch let failure as ZenFailure {
            XCTAssertEqual(failure, .app("That tab is gone. (not_found)"))
        }
    }

    func test_aNameIsTrimmed_andABlankOneClearsIt() throws {
        let named = tab("old")
        let document = document([named])

        XCTAssertNil(document.renamingTab(named.key, to: "")?.workspaces[0].tabs[0].name)
        XCTAssertNil(document.renamingTab(named.key, to: " \n")?.workspaces[0].tabs[0].name)
        XCTAssertEqual(document.renamingTab(named.key, to: " api ")?.workspaces[0].tabs[0].name, "api")
        XCTAssertEqual(
            document.renamingWorkspace(document.workspaces[0].key, to: "  api \n")?.workspaces[0].pinnedName, "api")
        XCTAssertNil(document.renamingWorkspace(document.workspaces[0].key, to: " ")?.workspaces[0].pinnedName)
    }
}
