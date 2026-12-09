import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .serialized)
@MainActor
final class PaneHeaderControlsTests {
    private let originalConfig = GeneralConfig.current
    private let mounted: MountedTab

    init() {
        GeneralConfig.setCurrentForTesting(.builtIn)
        mounted = MountedTab()
    }

    isolated deinit {
        mounted.shutdown()
        GeneralConfig.setCurrentForTesting(originalConfig)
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

    private func headerCount(in view: NSView) -> Int {
        view.subviews.reduce(0) { $0 + ($1 is PaneHeader ? 1 : 0) + headerCount(in: $1) }
    }

    private func openBottomDrawer() throws -> PanelHostView {
        run { tab.toggleBottomDrawer() }
        return try #require(mounted.drawers.first)
    }

    @Test func aDrawer_wearsOneHeader_withFocusModeAndClose() throws {
        let drawer = try openBottomDrawer()

        #expect(headerCount(in: drawer) == 1, "never two headers")
        #expect(drawer.shownHeaderForTesting?.visibleControlsForTesting == [.hideBottomDrawer, .focusMode, .close])
        #expect(drawer.header?.controlsShownForTesting == true, "focus lands in a drawer as it opens")
    }

    @Test func aDrawersPath_followsItsFolderTheMomentItChanges() throws {
        let drawer = try openBottomDrawer()
        let surface = try #require(mounted.surface(of: drawer))
        let folder = FileManager.default.temporaryDirectory

        surface.currentDirectory = folder
        surface.delegate?.surface(surface, cwdDidChange: folder)

        #expect(
            drawer.header?.pathForTesting == PathDisplay.abbreviatingHome(folder.path), "without waiting for a poll")
    }

    @Test func aDrawersFocusModeButton_asksForFocusModeOnTheDrawer_whichStaysLit() throws {
        let drawer = try openBottomDrawer()
        run { tab.navigate(.up) }
        #expect(mounted.focused !== drawer, "premise: focus left the drawer")

        try press(.focusMode, on: drawer)

        #expect(mounted.headerChords == [.toggleZoom])
        #expect(mounted.focused === drawer, "the press focuses the drawer it sits on")
        run { tab.toggleZoom() }
        #expect(drawer.isZoomed)
        #expect(drawer.header?.buttonForTesting(.focusMode)?.isActive == true)
    }

    @Test func focusMode_isDisabledOnALonePane_untilASecondPaneOrADrawerShares() throws {
        #expect(isEnabled(.focusMode, on: mounted.paneHosts.first) == false)

        run { tab.split(.vertical) }
        #expect(mounted.paneHosts.map { isEnabled(.focusMode, on: $0) } == [true, true])

        run { tab.closeFocused() }
        #expect(isEnabled(.focusMode, on: mounted.paneHosts.first) == false, "closing back to one pane")

        run { tab.toggleBottomDrawer() }
        #expect(isEnabled(.focusMode, on: mounted.paneHosts.first) == true, "a drawer shares the screen")

        run { tab.toggleBottomDrawer() }
        #expect(isEnabled(.focusMode, on: mounted.paneHosts.first) == false, "the drawer closed")
    }

    @Test func aZoomedPanesSplits_areDisabled_untilFocusModeEnds() throws {
        run { tab.split(.vertical) }
        let focused = try #require(mounted.focused)

        run { tab.toggleZoom() }
        #expect(focused.isZoomed)
        #expect(isEnabled(.splitVertical, on: focused) == false)
        #expect(isEnabled(.splitHorizontal, on: focused) == false)
        #expect(isEnabled(.focusMode, on: focused) == true, "it ends Focus Mode")

        run { tab.toggleZoom() }
        #expect(!focused.isZoomed)
        #expect(isEnabled(.splitVertical, on: focused) == true)
        #expect(isEnabled(.splitHorizontal, on: focused) == true)
    }

    @Test func aSplit_isDisabledOnAPaneTooNarrowForIt_andComesBackAsThePaneWidens() throws {
        for _ in 0..<3 {
            run { tab.split(.vertical) }
        }
        let narrow = try #require(mounted.focused)
        #expect(isEnabled(.splitVertical, on: narrow) == false)
        #expect(isEnabled(.splitHorizontal, on: narrow) == true, "it is still tall enough")

        mounted.resize(to: NSSize(width: 3600, height: 700))

        #expect(isEnabled(.splitVertical, on: narrow) == true)
    }

    @Test func aDrawersHideButton_asksToToggleItsDrawer_whichKeepsItsShell() throws {
        let drawer = try openBottomDrawer()
        let shell = try #require(mounted.surface(of: drawer))
        #expect(drawer.header?.buttonForTesting(.hideBottomDrawer)?.isHidden == false)

        try press(.hideBottomDrawer, on: drawer)
        #expect(mounted.headerChords == [.toggleBottomDrawer])
        run { tab.toggleBottomDrawer() }

        #expect(!mounted.isShown(drawer), "the drawer is still on screen")
        #expect(!shell.terminated, "hiding ended the drawer's shell")
        run { tab.toggleBottomDrawer() }
        #expect(mounted.isShown(drawer), "the same drawer comes back")
    }

    @Test func anUnfocusedDrawersHideButton_leavesFocusInThePane_notTheOtherDrawer() throws {
        let drawer = try openBottomDrawer()
        run { tab.toggleRightDrawer() }
        let pane = try #require(mounted.paneHosts.first)
        run { tab.focusActivePane() }
        #expect(mounted.focused === pane, "premise: focus sits in the pane")

        try press(.hideBottomDrawer, on: drawer)
        #expect(mounted.focused === pane, "the press took focus from the pane")
        run { tab.toggleBottomDrawer() }

        #expect(!mounted.isShown(drawer), "the drawer is still on screen")
        #expect(mounted.focused === pane, "hiding the drawer took focus from the pane")
    }

    @Test func aHiddenDrawersHideButton_asksForNothing() throws {
        let drawer = try openBottomDrawer()
        let hide = try #require(drawer.header?.buttonForTesting(.hideBottomDrawer))
        run { tab.toggleBottomDrawer() }
        #expect(!mounted.isShown(drawer), "premise: the drawer is hidden")

        hide.onClick()

        #expect(mounted.headerChords.isEmpty, "a Hide Drawer press on a hidden drawer would open it again")
    }
}
