import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class AgentPickerFloatTests: WindowTestCase {
    func test_reopenedFromAHelpersFloat_selectsTheNextWaitingAgent_beforeAndAfterTheAnswerIsReported() throws {
        let original = TerminalSurfaceFactory.makeOverride
        TerminalSurfaceFactory.makeOverride = { RecordingSurface() }
        let c = WindowController(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900), initialCWD: nil)
        defer {
            c.windowWillClose(Notification(name: NSWindow.willCloseNotification))
            AttentionCenter.shared.forget(windowID: c.windowID)
            TerminalSurfaceFactory.makeOverride = original
        }
        c.mountAndStart()
        let tab = try XCTUnwrap(c.activeWorkspace.activeID)
        let parent = try XCTUnwrap(c.controller(tab)?.paneHandles.first?.token)
        report(.working, from: try XCTUnwrap(c.shownSurface), in: c)
        let helpers = try (0..<3).map { _ in
            let token = try XCTUnwrap(c.openFloatPane(in: tab, running: nil, cwd: nil))
            c.updateRecord(pane: token) { $0.parent = parent }
            return try XCTUnwrap(c.pane(token: token)?.pane.surfaceID)
        }
        for helper in helpers { report(.blocked(.permission), from: helper, in: c) }

        c.handle(.command(.toggleAgentPicker))
        XCTAssertEqual(try selected(in: c), helpers[0])
        let picker = try XCTUnwrap(c.modal?.overlay as? AgentPickerOverlay)
        picker.activate(index: picker.selected, modifiers: [])
        XCTAssertEqual(c.shownSurface, helpers[0])

        c.handle(.command(.toggleAgentPicker))
        XCTAssertEqual(try selected(in: c), helpers[1])
        report(.working, from: helpers[0], in: c)
        XCTAssertEqual(try selected(in: c), helpers[1])
    }

    private func report(_ state: TerminalProgramStatus.State, from surface: SurfaceID, in c: WindowController) {
        c.attentionCoordinator.programStatusChanged(
            surface: surface, status: TerminalProgramStatus(state: state, app: "claude-code"))
        drainMainQueue()
    }

    private func selected(in c: WindowController) throws -> SurfaceID {
        let picker = try XCTUnwrap(c.modal?.overlay as? AgentPickerOverlay)
        return try XCTUnwrap(picker.rowIdentity(at: picker.selected) as? SurfaceID)
    }
}
