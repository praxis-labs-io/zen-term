import TabKit
import Testing
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct ToolbarButtonVisibilityTests {
    private static let holders: Set<ToolbarButton> = [.bottomDrawer, .rightDrawer, .scratch]
    private var visibility = ToolbarButtonVisibility(hidden: holders)

    private var visible: Set<ToolbarButton> { Self.holders.filter(visibility.isVisible) }

    private mutating func update(
        _ overlay: OverlayState = OverlayState(), scratchHoldsPage: Bool = false, tab: TabID = TabID(1),
        onScreen: Set<ToolbarButton> = []
    ) {
        visibility.update(
            tab: tab, overlay: overlay, scratchIsBusy: false, scratchHoldsPage: scratchHoldsPage,
            wantingAttention: [], onScreen: onScreen)
    }

    @Test mutating func aPageOutOfSightBringsBackOnlyItsOwnButton_untilItLeaves() {
        update(scratchHoldsPage: true)
        #expect(visible == [.scratch])

        update(OverlayState(bottomHoldsPage: true))
        #expect(visible == [.bottomDrawer])

        update(OverlayState(rightHoldsPage: true))
        #expect(visible == [.rightDrawer])

        update()
        #expect(visible.isEmpty)
    }

    @Test mutating func aPageOnScreenDoesNotBringItsButtonBack_butKeepsOneAlreadyShown() {
        let page = OverlayState(bottomHoldsPage: true)
        update(page, onScreen: [.bottomDrawer])
        #expect(visible.isEmpty)

        update(page)
        update(page, onScreen: [.bottomDrawer])
        #expect(visible == [.bottomDrawer])
    }

    @Test mutating func anotherTabDropsTheButtonAPageBroughtBack() {
        update(scratchHoldsPage: true)
        update(tab: TabID(2), onScreen: [.scratch])
        #expect(visible.isEmpty)
    }
}
