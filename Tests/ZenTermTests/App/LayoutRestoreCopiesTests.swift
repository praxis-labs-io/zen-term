import Foundation
import LayoutKit
import TerminalKit
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct LayoutRestoreCopiesTests {
    private static func copy(version: UInt64) throws -> LayoutCopies.Copy {
        let workspace = LayoutDocument.Workspace(
            key: UUID(), folder: "/air", configured: false, name: nil, pinnedName: nil, worktree: nil,
            tabs: [
                LayoutDocument.Tab(
                    key: UUID(), name: nil, panes: .leaf(LayoutDocument.Terminal(cwd: "/air", terminal: "t1")),
                    drawers: LayoutDocument.Drawers(), floats: [], recipe: nil)
            ])
        return LayoutCopies.Copy(
            machineID: "id-air", machine: "air", version: version,
            json: try LayoutDocument(workspaces: [workspace]).encoded())
    }

    @Test func aReopenReadsTheCopiesOnlyOnceTheLastWindowsWriteLands() async throws {
        let suite = "LayoutRestoreCopiesTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let copies = LayoutCopies(defaults: defaults)
        copies.keep(try Self.copy(version: 1))
        let written = try Self.copy(version: 2)

        let outcome = await AppDelegate.layoutRestore(
            load: {
                copies.keep(written)
                return nil
            },
            terminals: { RelaunchTerminals(live: []) }, removed: { _ in [] }, views: .keyed([]), copies: copies)

        guard case .loaded(_, let restored) = outcome else {
            Issue.record("the restore failed")
            return
        }
        #expect(restored["id-air"]?.seed?.version == 2)
    }
}
