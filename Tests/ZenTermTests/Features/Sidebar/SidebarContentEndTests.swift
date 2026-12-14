import AppKit
import OSLog
import TabKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm
@testable import ZenTermAppTestSupport

@Suite(.leakChecked, .serialized)
@MainActor
final class SidebarContentEndTests {
    private lazy var sidebar = SidebarController(
        onPalette: {}, onSettings: {}, onToggle: {}, onActivate: { _ in }, onNewWorktree: { _ in },
        onRenameWorkspace: { _ in }, onCloseWorkspace: { _ in }, onAdd: {}, docked: true, revealClock: ManualClock())
    private let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: SidebarView.width, height: 600), styleMask: [.titled],
        backing: .buffered, defer: false)

    init() { window.isReleasedWhenClosed = false }

    isolated deinit {
        sidebar.shutdown()
        window.close()
    }

    // AppKit reports a constraint conflict only to its log, so the test reads this process's.
    @Test func agentsComingAndGoing_neverConflictOverWhereTheContentEnds() throws {
        let start = Date()
        let content = try #require(window.contentView)
        content.addSubview(sidebar.view)
        sidebar.view.frame = content.bounds
        var agent = SidebarAgentItem(
            id: SurfaceID(raw: 1), state: .working, summary: "1", detail: "repo", message: nil)
        agent.place = SidebarAgentItem.Place(name: "repo", order: 0, machine: nil)

        for agents in [[agent], [], [agent], []] {
            sidebar.renderAgents(agents)
            sidebar.view.layoutSubtreeIfNeeded()
        }

        let store = try OSLogStore(scope: .currentProcessIdentifier)
        let conflicts = try store.getEntries(at: store.position(date: start)).compactMap { $0 as? OSLogEntryLog }
            .filter { $0.subsystem == "com.apple.AppKit" && $0.category == "Layout" }
            .filter { $0.composedMessage.contains("Unable to simultaneously satisfy constraints") }
        #expect(conflicts.isEmpty)
    }
}
