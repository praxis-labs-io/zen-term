import AppKit
import PaneKit
import TabKit
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class PaneDropWiringTests: WindowTestCase {
    private var originalOverride: (() -> TerminalSurface)?
    private var controller: WindowController?

    override func setUpWithError() throws {
        try super.setUpWithError()
        originalOverride = TerminalSurfaceFactory.makeOverride
        TerminalSurfaceFactory.makeOverride = { RecordingSurface() }
    }

    override func tearDownWithError() throws {
        controller?.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        controller.map { AttentionCenter.shared.forget(windowID: $0.windowID) }
        controller = nil
        TerminalSurfaceFactory.makeOverride = originalOverride
        try super.tearDownWithError()
    }

    private func makeWindow() throws -> (WindowController, TabController) {
        let c = WindowController(contentRect: NSRect(x: 0, y: 0, width: 1600, height: 900), initialCWD: nil)
        c.mountAndStart()
        controller = c
        let id = c.mintTabID()
        let workspace = WorkspaceController(
            id: c.mintWorkspaceID(), isConfigured: false, name: "api", folder: URL(fileURLWithPath: "/tmp"),
            firstTab: id)
        c.appendWorkspace(workspace)
        c.installController(id: id, in: workspace, cwd: nil, config: nil)
        c.reveal(id)
        c.window.contentView?.layoutSubtreeIfNeeded()
        let tab = try XCTUnwrap(c.controller(id))
        tab.split(.vertical)
        c.window.contentView?.layoutSubtreeIfNeeded()
        return (c, tab)
    }

    private func tiled(_ tab: TabController) -> [Int] { tab.tiledFrames.map(\.token) }

    func test_aDropOnASlot_placesThePane() throws {
        let (_, tab) = try makeWindow()
        let panes = tiled(tab)

        tab.onPaneDrop?(panes[1], .rootEdge(.left))

        XCTAssertEqual(tiled(tab), [panes[1], panes[0]])
    }

    func test_aPaneCardOrTabChipUnderTheTitlebar_isCoveredByAViewThatRefusesTheWindowMove() throws {
        let (c, _) = try makeWindow()
        let contentView = try XCTUnwrap(c.window.contentView)
        let frameView = try XCTUnwrap(contentView.superview)
        let header = PaneHeader(
            content: PaneHeader.Content(process: .shell, name: "zsh", path: "~/Dev"), controls: [.close],
            onControl: { _ in })
        let panel = PanelHostView(content: NSView(), header: header, onFocusRequest: {})
        panel.frame = NSRect(x: 300, y: contentView.bounds.maxY - 308, width: 400, height: 300)
        contentView.addSubview(panel)
        let chip = TerminalTabChip(
            id: TabID(99), index: 1, onClick: {}, onClose: {}, onDoubleClick: {}, directory: { nil })
        chip.frame = NSRect(x: 800, y: contentView.bounds.maxY - TabChip.height, width: 120, height: TabChip.height)
        contentView.addSubview(chip)

        c.window.update()

        XCTAssertTrue(c.window.isMovable)
        XCTAssertTrue(c.window.isMovableByWindowBackground)
        let covering: (NSRect) -> [TitlebarStillView] = { card in
            frameView.descendants(ofType: TitlebarStillView.self).filter {
                let covered = $0.convert($0.bounds, to: nil)
                return covered.minX == card.minX && covered.maxX == card.maxX && covered.maxY == card.maxY
                    && covered.height > 0
            }
        }
        for view in [panel, chip] {
            let card = view.convert(view.bounds, to: nil)
            XCTAssertEqual(covering(card).count, 1)
            XCTAssertEqual(covering(card).first?.mouseDownCanMoveWindow, false)

            view.removeFromSuperview()
            c.window.update()

            XCTAssertTrue(covering(card).isEmpty)
        }
    }
}
