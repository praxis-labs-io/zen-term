import Foundation
import LayoutKit
import ServerTestSupport
import TerminalKit
import WorktreeKit
import XCTest

@testable import ZenTerm

// Two writers of the layout document on the test's own zen-server session, never the user's server.
@MainActor
final class LayoutSyncServerTests: XCTestCase {
    private var root: TestServerRoot!

    override func setUpWithError() throws {
        try super.setUpWithError()
        guard FileManager.default.isExecutableFile(atPath: TestServerRoot.executable.path) else {
            throw XCTSkip("build ZenTerm Server with bin/build-zenterm-server to run the server tests")
        }
        root = try TestServerRoot()
    }

    override func tearDownWithError() throws {
        root?.end()
        try super.tearDownWithError()
    }

    private static func tab(_ cwd: String) -> LayoutDocument.Tab {
        LayoutDocument.Tab(
            key: UUID(), name: nil, panes: .leaf(LayoutDocument.Terminal(cwd: cwd)),
            drawers: LayoutDocument.Drawers(), floats: [], recipe: nil)
    }

    private static func split(_ tab: LayoutDocument.Tab, adding cwd: String) -> LayoutDocument.Tab {
        var tab = tab
        tab.panes = .split(axis: .vertical, ratio: 0.5, a: tab.panes, b: .leaf(LayoutDocument.Terminal(cwd: cwd)))
        return tab
    }

    func test_twoWritersChangingDifferentTabsOfOneWorkspaceAtTheSameVersion_bothLand() async throws {
        let server = root.terminalServer()
        var conflicts: [DocumentConflict] = []
        func slot() -> LayoutSyncSlot {
            LayoutSyncSlot(
                read: { try await server.loadDocument(named: LayoutDocument.name) },
                write: { json, version in
                    do {
                        return try await server.saveDocument(named: LayoutDocument.name, json: json, version: version)
                    } catch let conflict as DocumentConflict {
                        conflicts.append(conflict)
                        throw conflict
                    }
                })
        }
        let first = Self.tab("/a/1")
        let second = Self.tab("/a/2")
        let start = LayoutDocument.Workspace(
            key: UUID(), folder: "/a", configured: false, name: nil, pinnedName: nil, worktree: nil,
            tabs: [first, second])
        let here = slot()
        let there = slot()
        try await here.save(LayoutDocument(workspaces: [start]))
        let shared = try XCTUnwrap(here.version)
        var theirs = start
        theirs.tabs = [first, Self.split(second, adding: "/there")]
        var mine = start
        mine.tabs = [Self.split(first, adding: "/here"), second]

        try await there.save(LayoutDocument(workspaces: [theirs]))
        try await here.save(LayoutDocument(workspaces: [mine]))

        XCTAssertEqual(conflicts, [DocumentConflict(name: LayoutDocument.name, machine: nil)])
        let stored = try await server.loadDocument(named: LayoutDocument.name)
        XCTAssertEqual(stored.version, shared + 2, "each writer wrote at \(shared), and the conflict wrote once more")
        XCTAssertEqual(
            try LayoutDocument.decode(XCTUnwrap(stored.json)).workspaces.flatMap(\.tabs),
            [Self.split(first, adding: "/here"), Self.split(second, adding: "/there")])
    }
}
