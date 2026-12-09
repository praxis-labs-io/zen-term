import AppKit
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class PaneHeaderInteractionTests: WindowTestCase {
    private var originalOverride: (() -> TerminalSurface)?
    private var originalConfig: GeneralConfig!
    private var controller: WindowController?
    private var spawned: [RecordingSurface] = []
    private let root = FileManager.default.temporaryDirectory

    override func setUpWithError() throws {
        try super.setUpWithError()
        originalOverride = TerminalSurfaceFactory.makeOverride
        originalConfig = GeneralConfig.current
        TerminalSurfaceFactory.makeOverride = { [weak self] in
            let surface = RecordingSurface()
            self?.spawned.append(surface)
            return surface
        }
        GeneralConfig.setCurrentForTesting(.builtIn)
    }

    override func tearDownWithError() throws {
        controller?.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        controller = nil
        spawned = []
        TerminalSurfaceFactory.makeOverride = originalOverride
        GeneralConfig.setCurrentForTesting(originalConfig)
        try super.tearDownWithError()
    }

    private func makeWindow() -> WindowController {
        let c = WindowController(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 700), initialCWD: root)
        c.mountAndStart()
        controller = c
        return c
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap { descendants(of: $0) }
    }

    private func hosts(_ c: WindowController) -> [PanelHostView] {
        descendants(of: c.window.contentView!).compactMap { $0 as? PanelHostView }
    }

    private func paneHosts(_ c: WindowController) -> [PanelHostView] {
        hosts(c).filter { $0.header?.controlsForTesting.contains(.splitHorizontal) == true }
    }

    private func surface(of host: PanelHostView) -> RecordingSurface? {
        spawned.first { $0.view.isDescendant(of: host) }
    }

    private func click(_ control: PaneHeader.Control, on header: PaneHeader?, in window: NSWindow) throws {
        let button = try XCTUnwrap(header?.buttonForTesting(control), "no \(control) on this header")
        let point = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(
                NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            if type == .leftMouseDown { button.mouseDown(with: event) } else { button.mouseUp(with: event) }
        }
    }

    func test_theHeaderNamesWhatRunsAndWhere_whileTheTabReadsTheTitle() throws {
        let c = makeWindow()
        let host = try XCTUnwrap(paneHosts(c).first)
        let surface = try XCTUnwrap(surface(of: host))
        let header = try XCTUnwrap(host.shownHeaderForTesting, "a lone pane wears a header too")
        surface.currentDirectory = root
        let path = PathDisplay.abbreviatingHome(root.path)

        surface.foreground = .job("sleep", "60")
        surface.title = "✳ Deploying staging"
        c.pollTitlesForTesting()

        XCTAssertEqual(header.nameForTesting, "sleep", "the header names the program")
        XCTAssertEqual(header.pathForTesting, path, "and where it runs")
        XCTAssertEqual(c.tabTitleForTesting(index: 0), "Deploying staging", "the tab reads its title, status dropped")

        surface.foreground = nil
        surface.title = root.path
        c.pollTitlesForTesting()

        XCTAssertEqual(header.nameForTesting, "shell")
        XCTAssertEqual(c.tabTitleForTesting(index: 0), root.lastPathComponent, "a tab never shows a full path")
    }

    func test_aHeaderButton_actsOnItsOwnPane_notTheFocusedOne() throws {
        let c = makeWindow()
        c.handle(.splitVertical)
        c.window.contentView?.layoutSubtreeIfNeeded()
        let focused = try XCTUnwrap(c.focusedPanelForTesting)
        let other = try XCTUnwrap(paneHosts(c).first { $0 !== focused })
        let otherSurface = try XCTUnwrap(surface(of: other))

        try click(.close, on: other.header, in: c.window)

        XCTAssertTrue(otherSurface.terminated, "the clicked pane closed")
        XCTAssertEqual(paneHosts(c).count, 1)
        XCTAssertIdentical(paneHosts(c).first, focused, "the pane that held focus is the one left")
    }

    func test_clickingADrawersFocusModeAndHide_zoomsIt_thenHidesIt_keepingItsShell() throws {
        let c = makeWindow()
        c.handle(.toggleBottomDrawer)
        c.window.contentView?.layoutSubtreeIfNeeded()
        let drawer = try XCTUnwrap(hosts(c).first { !paneHosts(c).contains($0) })
        let shell = try XCTUnwrap(surface(of: drawer))

        try click(.focusMode, on: drawer.header, in: c.window)
        XCTAssertTrue(drawer.isZoomed, "Focus Mode did not zoom the drawer")
        XCTAssertEqual(drawer.header?.buttonForTesting(.focusMode)?.isActive, true)

        try click(.focusMode, on: drawer.header, in: c.window)
        try click(.hideBottomDrawer, on: drawer.header, in: c.window)
        c.window.contentView?.layoutSubtreeIfNeeded()

        XCTAssertFalse(drawer.isZoomed)
        XCTAssertNil(drawer.window, "Hide did not hide the drawer")
        XCTAssertFalse(shell.terminated, "hiding ended the drawer's shell")
    }

    func test_clickingScratchsHideAndAKeptFloatsMinimize_hidesEach_keepingItsProgram() throws {
        let probe = ToolFloat(
            id: "probe", order: 1, title: "Probe", icon: "hammer", command: "true", dir: nil,
            widthFraction: 0.6, heightFraction: 0.6, requiresGitRepo: false, persist: .window,
            toggle: Chord(command: true, control: true, key: "p"))
        var config = GeneralConfig.builtIn
        config.floats = [probe]
        GeneralConfig.setCurrentForTesting(config)
        let c = makeWindow()

        c.handle(.toggleToolFloat(ToolFloat.scratch.id))
        let scratch = try XCTUnwrap(spawned.last)
        try click(.hideScratch, on: try floatCard(c).header, in: c.window)
        XCTAssertFalse(c.floatsForTesting.isOpen, "Hide did not hide Scratch")
        XCTAssertFalse(scratch.terminated)

        c.handle(.toggleToolFloat(probe.id))
        let tool = try XCTUnwrap(spawned.last)
        XCTAssertFalse(tool === scratch, "premise: the probe float started its own program")
        try click(.minimize, on: try floatCard(c).header, in: c.window)
        XCTAssertFalse(c.floatsForTesting.isOpen, "Minimize did not hide the float")
        XCTAssertFalse(tool.terminated)
    }

    private func floatCard(_ c: WindowController) throws -> SurfaceFloatOverlay {
        try XCTUnwrap(descendants(of: c.window.contentView!).compactMap { $0 as? SurfaceFloatOverlay }.first)
    }

    func test_aFloatsClose_endsAnIdleFloat_andAsksFirstForABusyOne() throws {
        let c = makeWindow()
        c.handle(.toggleToolFloat(ToolFloat.scratch.id))
        let idle = try XCTUnwrap(spawned.last)

        try click(.end, on: try floatCard(c).header, in: c.window)

        XCTAssertTrue(idle.terminated, "an idle float ends without asking")
        XCTAssertNil(descendants(of: c.window.contentView!).first { $0 is ConfirmCard })
        c.handle(.toggleToolFloat(ToolFloat.scratch.id))
        let card = try floatCard(c)
        let surface = try XCTUnwrap(spawned.last)
        XCTAssertFalse(surface === idle, "premise: reopening starts a fresh program")
        surface.isBusy = true

        try click(.end, on: card.header, in: c.window)

        XCTAssertFalse(surface.terminated, "a busy float waits for the confirmation")
        XCTAssertNotNil(descendants(of: c.window.contentView!).first { $0 is ConfirmCard })
    }

    private func openProbeFloat(command: String) throws
        -> (WindowController, ToolFloat, PaneHeader?, RecordingSurface)
    {
        let probe = ToolFloat(
            id: "probe", order: 1, title: "Probe", icon: "hammer", command: command, dir: nil,
            widthFraction: 0.6, heightFraction: 0.6, requiresGitRepo: false, persist: .window,
            toggle: Chord(command: true, control: true, key: "p"))
        var config = GeneralConfig.builtIn
        config.floats = [probe]
        GeneralConfig.setCurrentForTesting(config)
        let c = makeWindow()
        c.handle(.toggleToolFloat(probe.id))
        let header = try floatCard(c).shownHeaderForTesting
        return (c, probe, header, try XCTUnwrap(spawned.last))
    }

    func test_aToolFloatsHeader_showsAnAgentUnderARuntime_asTheAgent() throws {
        let (c, _, header, surface) = try openProbeFloat(command: "codex")

        surface.foreground = .job("node", "30")
        c.pollTitlesForTesting()

        XCTAssertEqual(header?.processForTesting, ProcessIcon.forAgent("codex"), "not Node.js, the way a pane reads it")
    }
}
