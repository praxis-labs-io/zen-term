import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .serialized)
@MainActor
final class FocusModeTests {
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

    private func zoomedSplitPair() throws -> (zoomed: PanelHostView, other: PanelHostView) {
        run { tab.split(.vertical) }
        let right = try #require(mounted.focused)
        run { tab.navigate(.left) }
        let left = try #require(mounted.focused)
        #expect(left !== right)
        run { tab.toggleZoom() }
        #expect(left.isZoomed)
        return (left, right)
    }

    private func zoomedBottomDrawer() throws -> PanelHostView {
        run { tab.toggleBottomDrawer() }
        let drawer = try #require(mounted.drawers.first)
        run { tab.toggleZoom() }
        #expect(drawer.isZoomed)
        return drawer
    }

    @Test func aZoomedDrawersOwnToggle_endsFocusMode_andHidesIt() throws {
        let drawer = try zoomedBottomDrawer()
        let shell = try #require(mounted.surface(of: drawer))

        run { tab.toggleBottomDrawer() }

        #expect(!drawer.isZoomed)
        #expect(!mounted.isShown(drawer), "the drawer is still on screen")
        #expect(mounted.paneHosts.first.map(mounted.isShown) == true, "the panes are back")
        #expect(!shell.terminated)
        #expect(mounted.focusModeToasts.isEmpty, "it toasted instead")
    }

    @Test func aClosedDrawersToggle_whileTheOtherDrawerIsZoomed_opensItZoomed() throws {
        let bottom = try zoomedBottomDrawer()

        run { tab.toggleRightDrawer() }

        let right = try #require(mounted.drawers.first, "the right drawer did not open")
        #expect(right !== bottom)
        #expect(right.isZoomed)
        #expect(!bottom.isZoomed)
        #expect(!mounted.isShown(bottom), "the bottom drawer shows beside the zoom")
        #expect(mounted.focusModeToasts.isEmpty)
    }

    @Test func anOpenDrawerCoveredByAZoomedDrawer_takesFocusMode_onItsToggle() throws {
        run { tab.toggleRightDrawer() }
        let right = try #require(mounted.drawers.first)
        run { tab.toggleBottomDrawer() }
        let bottom = try #require(mounted.drawers.first { $0 !== right })
        run { tab.toggleZoom() }
        #expect(bottom.isZoomed)

        run { tab.toggleRightDrawer() }

        #expect(right.isZoomed, "Focus Mode did not move to the right drawer")
        #expect(mounted.isShown(right), "the right drawer closed")
        #expect(!bottom.isZoomed)
        #expect(!mounted.isShown(bottom), "the bottom drawer shows beside the zoom")
        #expect(mounted.focusModeToasts.isEmpty)
    }

    @Test func anOpenDrawerCoveredByAZoomedPane_takesFocusMode_onItsToggle() throws {
        run { tab.toggleBottomDrawer() }
        let drawer = try #require(mounted.drawers.first)
        run { tab.navigate(.up) }
        let pane = try #require(mounted.focused)
        #expect(mounted.paneHosts.contains(pane))
        run { tab.toggleZoom() }
        #expect(pane.isZoomed)
        #expect(!mounted.isShown(drawer))

        run { tab.toggleBottomDrawer() }

        #expect(drawer.isZoomed, "Focus Mode did not move to the drawer")
        #expect(mounted.isShown(drawer), "the drawer closed")
        #expect(!pane.isZoomed)
        #expect(mounted.focused === drawer)

        run { tab.toggleBottomDrawer() }

        #expect(!drawer.isZoomed)
        #expect(!mounted.isShown(drawer), "its own toggle did not hide it")
        #expect(mounted.isShown(pane), "the pane is back")
        #expect(!pane.isZoomed)
    }

    @Test func aClosedDrawersToggle_whileAPaneIsZoomed_opensItZoomed() throws {
        let (zoomed, other) = try zoomedSplitPair()

        run { tab.toggleBottomDrawer() }

        let drawer = try #require(mounted.drawers.first, "the drawer did not open")
        #expect(drawer.isZoomed)
        #expect(mounted.focused === drawer)
        #expect(!zoomed.isZoomed)
        #expect(!mounted.isShown(other), "the panes show beside the zoom")
        #expect(mounted.focusModeToasts.isEmpty)
    }

    @Test func navLeft_inFocusMode_asksPastTheLeftEdge_andKeepsTheZoom() throws {
        let (zoomed, _) = try zoomedSplitPair()
        var askedPastLeftEdge = 0
        tab.focusPastLeftEdge = {
            askedPastLeftEdge += 1
            return true
        }

        run { tab.navigate(.left) }

        #expect(askedPastLeftEdge == 1, "nav left did not offer focus to what sits past the left edge")
        #expect(zoomed.isZoomed, "reaching past the left edge ended Focus Mode")
        #expect(mounted.focusModeToasts.isEmpty)
    }

    @Test func navRight_inFocusMode_toasts_andKeepsTheZoom() throws {
        let (zoomed, _) = try zoomedSplitPair()

        run { tab.navigate(.right) }

        #expect(zoomed.isZoomed)
        #expect(mounted.focused === zoomed)
        #expect(mounted.focusModeToasts.count == 1)
    }

    @Test func aPaneCycle_inFocusMode_toasts_andKeepsTheZoom() throws {
        let (zoomed, _) = try zoomedSplitPair()

        run { tab.cyclePane(1) }

        #expect(zoomed.isZoomed)
        #expect(mounted.focused === zoomed)
        #expect(mounted.focusModeToasts.count == 1)
    }

    @Test func splitAndResize_inFocusMode_stillToast() throws {
        let (zoomed, _) = try zoomedSplitPair()

        run { tab.split(.vertical) }

        #expect(zoomed.isZoomed)
        #expect(mounted.focusModeToasts.count == 1, "split did not toast")

        run { tab.resize(.left) }

        #expect(zoomed.isZoomed)
        #expect(mounted.focusModeToasts.count == 2, "resize did not toast")
        run { tab.toggleZoom() }
        #expect(mounted.paneHosts.count == 2, "the split went through behind the zoom")
    }
}
