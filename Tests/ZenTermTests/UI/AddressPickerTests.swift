import AppKit
import PageKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct AddressPickerTests {
    private func sampleList() throws -> (list: PageAddressList, history: [PageHistoryEntry], recent: RecentPage) {
        let first = PageHistoryEntry(
            offset: 0, url: try #require(URL(string: "https://example.com/docs/start")), title: "Getting Started")
        let second = PageHistoryEntry(
            offset: -1, url: try #require(URL(string: "http://localhost:3000/settings")), title: "Settings")
        let open = PageAddressList.OpenPage(
            token: 41, title: "Projects", url: URL(string: "http://localhost:3001/projects"),
            file: nil, workspace: "Craftwork", folder: nil)
        let recentURL = try #require(URL(string: "https://swift.org/documentation"))
        let recent = try #require(RecentPage(url: recentURL, title: "Swift Docs"))
        let list = PageAddressList(
            history: [first, second], openPages: [open], recent: [recent], workspace: nil, machine: nil)
        return (list, [first, second], recent)
    }

    @Test func opening_prefillsCurrentFullAddress_andListsAllUnfilteredSections() throws {
        var state = AddressPicker.State()
        let (list, _, _) = try sampleList()

        state.open(address: "https://example.com/docs/start", list: list)

        #expect(state.isOpen)
        #expect(state.input == "https://example.com/docs/start")
        #expect(state.typed == "")
        #expect(state.shown.map(\.caption) == ["This Pane", "Open Pages", "Recent"])
        #expect(state.matches.count == 4)
        #expect(state.pick == nil, "nothing is highlighted until an arrow moves")
    }

    @Test func openingBlankAddress_staysOpenWithEmptyInputAndZeroRows() {
        var state = AddressPicker.State()
        let empty = PageAddressList(history: [], openPages: [], recent: [], workspace: nil, machine: nil)

        state.open(address: "", list: empty)

        #expect(state.isOpen)
        #expect(state.input == "")
        #expect(state.matches.isEmpty)
        #expect(state.submitAction() == .text(""))
    }

    @Test func theFooterOffersOpen_onlyWhileTheInputHoldsText() {
        var state = AddressPicker.State()

        state.open(address: "", list: nil)
        #expect(state.inputHint == nil)

        state.type("a.com", reload: { nil })
        #expect(state.inputHint == PageAddressList.openHint)

        state.type("  ", reload: { nil })
        #expect(state.inputHint == nil)
    }

    @Test func typingWithZeroMatches_keepsStateOpen_andSubmitsTypedURL() throws {
        var state = AddressPicker.State()
        let (list, _, _) = try sampleList()
        state.open(address: "https://example.com/docs/start", list: list)

        state.type("https://brand-new-site.test/path", reload: { list })

        #expect(state.isOpen)
        #expect(state.matches.isEmpty)
        #expect(state.pick == nil)
        #expect(state.submitAction() == .text("https://brand-new-site.test/path"))
    }

    @Test func arrowsNavigateAcrossSections_andReturnPicksHighlightedRow() throws {
        var state = AddressPicker.State()
        let (list, history, _) = try sampleList()
        state.open(address: "https://example.com/docs/start", list: list)

        let step1 = state.keepsArrow(1)
        #expect(step1)
        #expect(state.pick == .history(history[0].id))
        let step2 = state.keepsArrow(1)
        #expect(step2)
        #expect(state.pick == .history(history[1].id))
        let step3 = state.keepsArrow(1)
        #expect(step3)
        #expect(state.pick == .page(token: 41))
        let stepBack = state.keepsArrow(-1)
        #expect(stepBack)
        #expect(state.pick == .history(history[1].id))
        let stepForward = state.keepsArrow(1)
        #expect(stepForward)
        #expect(state.submitAction() == .pick(.page(token: 41)))

        state.close()
        #expect(!state.isOpen)
        #expect(state.pick == nil)
    }

    @Test func clearingHistoryReloadsSectionsWhileOpen() throws {
        var state = AddressPicker.State()
        let (list, history, _) = try sampleList()
        state.open(address: "https://example.com/docs/start", list: list)
        #expect(state.shown.map(\.caption) == ["This Pane", "Open Pages", "Recent"])

        let updated = PageAddressList(history: history, openPages: [], recent: [], workspace: nil, machine: nil)
        state.clearHistory(reload: { updated })

        #expect(state.isOpen)
        #expect(state.shown.map(\.caption) == ["This Pane"])
    }

    @Test func missingFilesReadTheListAgain_butHoldItUnderAHighlightUntilTheNextKey() throws {
        let (list, history, _) = try sampleList()
        let updated = PageAddressList(history: history, openPages: [], recent: [], workspace: nil, machine: nil)
        var state = AddressPicker.State()
        state.open(address: "", list: list)

        state.filesChanged(whileHighlighted: true, reload: { updated })
        #expect(state.shown.map(\.caption) == ["This Pane", "Open Pages", "Recent"])
        let readAgain = state.type("s", reload: { updated })
        #expect(readAgain)
        #expect(state.sections.map(\.caption) == ["This Pane"])
        let readTwice = state.type("se", reload: { list })
        #expect(!readTwice)

        state.open(address: "", list: list)
        state.filesChanged(whileHighlighted: false, reload: { updated })
        #expect(state.shown.map(\.caption) == ["This Pane"])
    }

    @Test func boundedHorizontal_capsAtModalPalette_centersOnAnchorWithinInsetBounds_andInsetsNarrowerPanes() {
        let inset = ChromeMetrics.Spacing.s16
        let wide = ListPopover.boundedHorizontal(
            anchorRect: NSRect(x: 150, y: 560, width: 620, height: 20),
            boundsRect: NSRect(x: 10, y: 560, width: 880, height: 20),
            maxWidth: ChromeMetrics.Modal.palette, containerWidth: 1000, inset: inset)
        #expect(wide.width == ChromeMetrics.Modal.palette)
        #expect(wide.x == 460 - ChromeMetrics.Modal.palette / 2)

        let clampedRight = ListPopover.boundedHorizontal(
            anchorRect: NSRect(x: 200, y: 560, width: 380, height: 20),
            boundsRect: NSRect(x: 10, y: 560, width: 620, height: 20),
            maxWidth: ChromeMetrics.Modal.palette, containerWidth: 1000, inset: inset)
        #expect(clampedRight.width == ChromeMetrics.Modal.palette)
        #expect(clampedRight.x == 630 - inset - ChromeMetrics.Modal.palette)

        let clampedLeft = ListPopover.boundedHorizontal(
            anchorRect: NSRect(x: 720, y: 560, width: 140, height: 20),
            boundsRect: NSRect(x: 710, y: 560, width: 680, height: 20),
            maxWidth: ChromeMetrics.Modal.palette, containerWidth: 1400, inset: inset)
        #expect(clampedLeft.width == ChromeMetrics.Modal.palette)
        #expect(clampedLeft.x == 710 + inset)

        let narrow = ListPopover.boundedHorizontal(
            anchorRect: NSRect(x: 100, y: 560, width: 160, height: 20),
            boundsRect: NSRect(x: 40, y: 560, width: 300, height: 20),
            maxWidth: ChromeMetrics.Modal.palette, containerWidth: 1000, inset: inset)
        #expect(narrow.width == 300 - inset * 2)
        #expect(narrow.x == 40 + inset)

        let drawer = ListPopover.boundedHorizontal(
            anchorRect: NSRect(x: 620, y: 560, width: 280, height: 20),
            boundsRect: NSRect(x: 574, y: 560, width: 416, height: 20),
            maxWidth: ChromeMetrics.Modal.palette, containerWidth: 1000, inset: inset)
        #expect(drawer.width == 416 - inset * 2)
        #expect(drawer.x == 574 + inset)
    }

    @Test func aboveTrailing_endsInsideItsAnchorsTrailingEdge_andSitsAboveIt() {
        let bar = NSRect(x: 200, y: 100, width: 560, height: 33)
        let x = ListPopover.trailingOrigin(anchorRect: bar, width: 220, containerWidth: 1000, inset: 8)
        #expect(x + 220 == bar.maxX - 8)

        let placed = ListPopover.verticalOrigin(
            anchorRect: bar, cardHeight: 90, containerHeight: 600, forceAbove: true)
        #expect(placed.above)
        #expect(placed.y >= bar.maxY)
    }

    @Test func cardHeight_collapsesToHeaderOnlyWhenRowsAreEmpty() {
        let header = ChromeMetrics.Height.lg
        let collapsed = ListPopover.cardHeight(headerHeight: header, rowsEmpty: true, contentHeight: 0, maxHeight: 500)
        let expanded = ListPopover.cardHeight(
            headerHeight: header, rowsEmpty: false, contentHeight: 120, maxHeight: 500)

        #expect(collapsed == header)
        #expect(expanded == header + ChromeMetrics.Border.width + 120 + ChromeMetrics.Spacing.s6 * 2)

        let footed = ListPopover.cardHeight(
            headerHeight: header, footerHeight: HintFooter.height, rowsEmpty: false, contentHeight: 120, maxHeight: 500)
        #expect(footed == expanded + HintFooter.height)
    }

    @Test func verticalOrigin_keepsLockedSideAcrossFiltering() {
        let lowHeader = NSRect(x: 10, y: 80, width: 400, height: 20)
        let opened = ListPopover.verticalOrigin(
            anchorRect: lowHeader, cardHeight: 200, containerHeight: 600, forceAbove: true)
        let filteredEmpty = ListPopover.verticalOrigin(
            anchorRect: lowHeader, cardHeight: ChromeMetrics.Height.lg, containerHeight: 600, forceAbove: true)

        #expect(opened.above)
        #expect(filteredEmpty.above)
        #expect(filteredEmpty.y == opened.y)
    }

    @Test func addressPill_supportsKeyboardActivationAndAccessibilityPress() throws {
        let field = PaneAddressField(text: NSTextField(labelWithString: "example.com"), font: ChromeType.font(.small))
        #expect(!field.acceptsFirstResponder)
        #expect(!field.isAccessibilityElement())

        var opens = 0
        field.isField = true
        field.onOpenPicker = { opens += 1 }

        #expect(field.acceptsFirstResponder)
        #expect(field.isAccessibilityElement())
        #expect(field.accessibilityRole() == .button)
        #expect(field.accessibilityPerformPress())
        #expect(opens == 1)

        field.keyDown(with: try TypedKey.returnKey.event())
        #expect(opens == 2)
        field.keyDown(with: try TypedKey.space.event())
        #expect(opens == 3)
    }
}
