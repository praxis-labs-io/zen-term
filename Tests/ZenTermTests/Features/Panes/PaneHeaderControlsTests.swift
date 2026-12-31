import AppKit
import PaneKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .serialized, .scopedMotion)
@MainActor
final class PaneHeaderControlsTests {
    private let mounted: MountedTab

    init() {
        mounted = MountedTab()
    }

    isolated deinit {
        mounted.shutdown()
    }

    private var tab: TabController { mounted.tab }

    private func run(_ action: () -> Void) {
        action()
        mounted.settle()
    }

    private func press(_ control: PaneHeader.Control, on host: PanelHostView?) throws {
        let button = try #require(host?.header?.buttonForTesting(control), "no \(control) on this header")
        button.onClick()
        mounted.settle()
    }

    private func isEnabled(_ control: PaneHeader.Control, on host: PanelHostView?) -> Bool? {
        host?.header?.buttonForTesting(control)?.isEnabled
    }

    private func isHidden(_ control: PaneHeader.Control, on host: PanelHostView?) -> Bool? {
        host?.header?.buttonForTesting(control)?.isHidden
    }

    private func headerCount(in view: NSView) -> Int {
        view.subviews.reduce(0) { $0 + ($1 is PaneHeader ? 1 : 0) + headerCount(in: $1) }
    }

    private func openBottomDrawer() throws -> PanelHostView {
        run { tab.toggleDrawer(.bottom) }
        return try #require(mounted.drawers.first)
    }

    @Test func aDrawer_wearsOneHeader_withFocusModeAndClose() throws {
        let drawer = try openBottomDrawer()

        #expect(headerCount(in: drawer) == 1, "never two headers")
        #expect(drawer.shownHeaderForTesting?.visibleControlsForTesting == [.hideBottomDrawer, .focusMode, .close])
    }

    @Test func aDrawersPath_followsItsFolderTheMomentItChanges() throws {
        let drawer = try openBottomDrawer()
        let surface = try #require(mounted.surface(of: drawer))
        let folder = FileManager.default.temporaryDirectory

        surface.currentDirectory = folder
        surface.delegate?.surface(surface, cwdDidChange: folder)

        #expect(
            drawer.header?.pathForTesting == HomeFolder.abbreviating(folder.path), "without waiting for a poll")
    }

    @Test func aDrawersFocusModeButton_asksForFocusModeOnTheDrawer_whichStaysLit() throws {
        let drawer = try openBottomDrawer()
        run { tab.navigate(.up) }
        #expect(mounted.focused !== drawer, "premise: focus left the drawer")

        try press(.focusMode, on: drawer)

        #expect(mounted.headerChords == [.command(.toggleFocusMode)])
        #expect(mounted.focused === drawer, "the press focuses the drawer it sits on")
        run { tab.toggleZoom() }
        #expect(drawer.isZoomed)
        #expect(drawer.header?.buttonForTesting(.focusMode)?.isActive == true)
    }

    @Test func focusMode_isHiddenOnALonePane_untilASecondPaneOrADrawerShares() throws {
        #expect(isHidden(.focusMode, on: mounted.paneHosts.first) == true)
        #expect(isEnabled(.focusMode, on: mounted.paneHosts.first) == false)

        run { tab.split(.vertical) }
        #expect(mounted.paneHosts.map { isHidden(.focusMode, on: $0) } == [false, false])
        #expect(mounted.paneHosts.map { isEnabled(.focusMode, on: $0) } == [true, true])

        run { tab.closeFocused() }
        #expect(isHidden(.focusMode, on: mounted.paneHosts.first) == true, "closing back to one pane")
        #expect(isEnabled(.focusMode, on: mounted.paneHosts.first) == false, "closing back to one pane")

        run { tab.toggleDrawer(.bottom) }
        #expect(isHidden(.focusMode, on: mounted.paneHosts.first) == false, "a drawer shares the screen")
        #expect(isEnabled(.focusMode, on: mounted.paneHosts.first) == true, "a drawer shares the screen")

        run { tab.toggleDrawer(.bottom) }
        #expect(isHidden(.focusMode, on: mounted.paneHosts.first) == true, "the drawer closed")
        #expect(isEnabled(.focusMode, on: mounted.paneHosts.first) == false, "the drawer closed")
    }

    @Test func aZoomedPanesSplits_areHidden_untilFocusModeEnds() throws {
        mounted.resize(to: NSSize(width: 1600, height: 700))
        run { tab.split(.vertical) }
        let focused = try #require(mounted.focused)

        run { tab.toggleZoom() }
        #expect(focused.isZoomed)
        #expect(isHidden(.splitVertical, on: focused) == true)
        #expect(isHidden(.splitHorizontal, on: focused) == true)
        #expect(isEnabled(.splitVertical, on: focused) == false)
        #expect(isEnabled(.splitHorizontal, on: focused) == false)
        #expect(isHidden(.focusMode, on: focused) == false, "it ends Focus Mode")
        #expect(isEnabled(.focusMode, on: focused) == true, "it ends Focus Mode")

        run { tab.toggleZoom() }
        #expect(!focused.isZoomed)
        #expect(isHidden(.splitVertical, on: focused) == false)
        #expect(isHidden(.splitHorizontal, on: focused) == false)
        #expect(isEnabled(.splitVertical, on: focused) == true)
        #expect(isEnabled(.splitHorizontal, on: focused) == true)
    }

    @Test func aSplit_isHiddenOnAPaneTooNarrowForIt_andComesBackAsThePaneWidens() throws {
        for _ in 0..<3 {
            run { tab.split(.vertical) }
        }
        let narrow = try #require(mounted.focused)
        #expect(isHidden(.splitVertical, on: narrow) == true)
        #expect(isEnabled(.splitVertical, on: narrow) == false)
        #expect(isHidden(.splitHorizontal, on: narrow) == false, "it is still tall enough")
        #expect(isEnabled(.splitHorizontal, on: narrow) == true, "it is still tall enough")

        mounted.resize(to: NSSize(width: 3600, height: 700))

        #expect(isHidden(.splitVertical, on: narrow) == false)
        #expect(isEnabled(.splitVertical, on: narrow) == true)
    }

    @Test func aSinglePanePageTab_hidesBackAndFocusMode_withoutForward() throws {
        let pageTab = TabController(
            initialCWD: nil, initialPage: PageLaunch(address: "", record: PaneRecord()),
            makeSurface: { RecordingSurface() })
        defer { pageTab.shutdown(by: .agent) }
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 1200, height: 700))
        pageTab.view.frame = root.bounds
        pageTab.view.autoresizingMask = [.width, .height]
        root.addSubview(pageTab.view)
        pageTab.start()
        root.layoutSubtreeIfNeeded()

        let header = try #require(Self.headers(in: pageTab.view).first)
        #expect(header.controlsForTesting == [.back, .reload, .splitHorizontal, .splitVertical, .focusMode, .close])
        #expect(header.visibleControlsForTesting == [.reload, .splitHorizontal, .splitVertical, .close])
        #expect(header.buttonForTesting(.back)?.isHidden == true)
        #expect(header.buttonForTesting(.back)?.isEnabled == false)
        #expect(header.buttonForTesting(.focusMode)?.isHidden == true)
        #expect(header.buttonForTesting(.focusMode)?.isEnabled == false)
    }

    @Test func aTiledAndDrawerPage_omitForward_andHideBackWithNoHistory() throws {
        mounted.resize(to: NSSize(width: 1600, height: 700))
        let anchor = try #require(tab.paneHandles.first?.token)
        run { _ = tab.openPage(.init(address: "", record: .init()), beside: anchor, toward: .right, cwd: nil) }
        let tiledHeader = try #require(
            mounted.paneHosts.compactMap(\.header).first { $0.controlsForTesting.contains(.back) })
        #expect(
            tiledHeader.controlsForTesting == [.back, .reload, .splitHorizontal, .splitVertical, .focusMode, .close])
        #expect(
            tiledHeader.visibleControlsForTesting == [.reload, .splitHorizontal, .splitVertical, .focusMode, .close])

        run { _ = tab.openDrawerPage(.init(address: "", record: .init()), at: .right, cwd: nil) }
        let drawerHeader = try #require(mounted.drawers.first?.header)
        #expect(drawerHeader.controlsForTesting == [.back, .reload, .hideRightDrawer, .focusMode, .close])
        #expect(drawerHeader.visibleControlsForTesting == [.reload, .hideRightDrawer, .focusMode, .close])
        #expect(drawerHeader.buttonForTesting(.back)?.isHidden == true)
        #expect(drawerHeader.buttonForTesting(.back)?.isEnabled == false)
    }

    private static func headers(in view: NSView) -> [PaneHeader] {
        (view as? PaneHeader).map { [$0] } ?? view.subviews.flatMap(headers(in:))
    }

    @Test func aDrawersHideButton_asksToToggleItsDrawer_whichKeepsItsShell() throws {
        let drawer = try openBottomDrawer()
        let shell = try #require(mounted.surface(of: drawer))
        #expect(drawer.header?.buttonForTesting(.hideBottomDrawer)?.isHidden == false)

        try press(.hideBottomDrawer, on: drawer)
        #expect(mounted.headerChords == [.command(.toggleBottomDrawer)])
        run { tab.toggleDrawer(.bottom) }

        #expect(!mounted.isShown(drawer), "the drawer is still on screen")
        #expect(!shell.terminated, "hiding ended the drawer's shell")
        run { tab.toggleDrawer(.bottom) }
        #expect(mounted.isShown(drawer), "the same drawer comes back")
    }

    @Test func anUnfocusedDrawersHideButton_leavesFocusInThePane_notTheOtherDrawer() throws {
        let drawer = try openBottomDrawer()
        run { tab.toggleDrawer(.right) }
        let pane = try #require(mounted.paneHosts.first)
        run { tab.focusActivePane() }
        #expect(mounted.focused === pane, "premise: focus sits in the pane")

        try press(.hideBottomDrawer, on: drawer)
        #expect(mounted.focused === pane, "the press took focus from the pane")
        run { tab.toggleDrawer(.bottom) }

        #expect(!mounted.isShown(drawer), "the drawer is still on screen")
        #expect(mounted.focused === pane, "hiding the drawer took focus from the pane")
    }

    @Test func aHiddenDrawersHideButton_asksForNothing() throws {
        let drawer = try openBottomDrawer()
        let hide = try #require(drawer.header?.buttonForTesting(.hideBottomDrawer))
        run { tab.toggleDrawer(.bottom) }
        #expect(!mounted.isShown(drawer), "premise: the drawer is hidden")

        hide.onClick()

        #expect(mounted.headerChords.isEmpty, "a Hide Drawer press on a hidden drawer would open it again")
    }
}
