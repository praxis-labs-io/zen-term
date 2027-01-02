import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct SidebarDockRoomTests {
    private let wide: CGFloat = 1600

    private func canDock(frame: CGFloat, panesNeed: CGFloat?, docked: Bool) -> Bool {
        SidebarController.canDock(contentWidth: frame, frameWidth: frame, panesNeed: panesNeed, docked: docked)
    }

    @Test func aDockedSidebar_yields_onceTheWindowIsNarrowerThanItsPanesNeed() {
        #expect(canDock(frame: 1000, panesNeed: 1000, docked: true))
        #expect(!canDock(frame: 999, panesNeed: 1000, docked: true))
    }

    @Test func anUndockedSidebar_docks_onlyWithRoomForItsWidthBesideThePanes() {
        let panes: CGFloat = 700
        #expect(canDock(frame: panes + SidebarController.dockedWidth, panesNeed: panes, docked: false))
        #expect(!canDock(frame: panes + SidebarController.dockedWidth - 1, panesNeed: panes, docked: false))
    }

    @Test func theWindowsOwnMinimumStillHolds_whenThePanesNeedLess() {
        let threshold = SidebarController.minimumDockableWidth
        #expect(canDock(frame: threshold, panesNeed: 100, docked: true))
        #expect(!canDock(frame: threshold - 1, panesNeed: 100, docked: true))
        #expect(canDock(frame: wide, panesNeed: nil, docked: false), "a tab not yet laid out asks nothing")
    }
}
