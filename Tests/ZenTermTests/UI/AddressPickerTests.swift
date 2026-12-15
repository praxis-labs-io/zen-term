import AppKit
import PageKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .scopedMotion)
@MainActor
struct AddressPickerTests {
    private func makeFixture(
        containerWidth: CGFloat = 900, headerX: CGFloat = 10, headerWidth: CGFloat = 880
    ) -> (host: NSView, header: NSView, anchor: NSView, picker: AddressPicker) {
        let host = NSView(frame: NSRect(x: 0, y: 0, width: containerWidth, height: 600))
        let header = NSView(frame: NSRect(x: headerX, y: 560, width: headerWidth, height: 20))
        let anchor = NSView(frame: NSRect(x: 100, y: 0, width: 200, height: 20))
        header.addSubview(anchor)
        host.addSubview(header)
        let picker = AddressPicker(anchor: anchor, boundsView: header, host: { host })
        return (host, header, anchor, picker)
    }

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
        let (_, _, _, picker) = makeFixture()
        let (list, _, _) = try sampleList()
        picker.source = { list }

        picker.open(address: "https://example.com/docs/start")

        #expect(picker.isOpen)
        #expect(picker.inputField.stringValue == "https://example.com/docs/start")
        #expect(picker.shownSections.map(\.caption) == ["This Pane", "Open Pages", "Recent"])
        #expect(picker.shownRowCount == 4)
        #expect(picker.pick == nil, "nothing is highlighted until an arrow moves")
    }

    @Test func openingBlankAddress_keepsEmptyInputWithPlaceholder_andOpensEvenWithNoRows() {
        let (_, _, _, picker) = makeFixture()
        picker.source = { PageAddressList(history: [], openPages: [], recent: [], workspace: nil, machine: nil) }

        picker.open(address: "")

        #expect(picker.isOpen)
        #expect(picker.inputField.stringValue == "")
        #expect(picker.inputField.placeholderAttributedString?.string == AddressPicker.placeholder)
        #expect(picker.shownRowCount == 0)
    }

    @Test func typingWithZeroMatches_keepsPickerOpenInPlace_andReturnSubmitsTypedURL() throws {
        let (_, _, _, picker) = makeFixture()
        let (list, _, _) = try sampleList()
        picker.source = { list }
        var submitted: [String] = []
        var dismissed = 0
        picker.onSubmit = { text in
            submitted.append(text)
            return true
        }
        picker.onDismiss = { dismissed += 1 }

        picker.open(address: "https://example.com/docs/start")
        let initialCard = try #require(picker.cardView)
        let initialHeight = try #require(picker.cardFrame?.height)

        picker.type("https://brand-new-site.test/path")

        #expect(picker.isOpen, "zero matches must keep the input card open")
        #expect(picker.shownRowCount == 0)
        #expect(picker.cardView === initialCard, "filtering updates rows in place without replacing the card")
        #expect(picker.inputField.isDescendant(of: initialCard))
        let collapsedHeight = try #require(picker.cardFrame?.height)
        #expect(collapsedHeight == ChromeMetrics.Height.lg)
        #expect(collapsedHeight < initialHeight)

        picker.submitCurrent()

        #expect(submitted == ["https://brand-new-site.test/path"])
        #expect(!picker.isOpen)
        #expect(dismissed == 1)
    }

    @Test func invalidSubmit_keepsPickerOpenWithoutDismissing() throws {
        let (_, _, _, picker) = makeFixture()
        let (list, _, _) = try sampleList()
        picker.source = { list }
        var dismissed = 0
        picker.onSubmit = { _ in false }
        picker.onDismiss = { dismissed += 1 }

        picker.open(address: "")
        picker.type("not valid")
        picker.submitCurrent()

        #expect(picker.isOpen)
        #expect(dismissed == 0)
    }

    @Test func arrowsNavigateAcrossSections_andReturnPicksHighlightedRow() throws {
        let (_, _, _, picker) = makeFixture()
        let (list, history, _) = try sampleList()
        picker.source = { list }
        var events: [String] = []
        picker.onDismiss = { events.append("dismiss") }
        picker.onPick = { pick in
            if case .page(let token) = pick { events.append("page:\(token)") }
            if case .history(let id) = pick { events.append("history:\(id == history[0].id)") }
        }

        picker.open(address: "https://example.com/docs/start")
        #expect(picker.keepsArrow(1))
        #expect(picker.pick == .history(history[0].id))
        #expect(picker.keepsArrow(1))
        #expect(picker.pick == .history(history[1].id))
        #expect(picker.keepsArrow(1))
        #expect(picker.pick == .page(token: 41))
        #expect(picker.keepsArrow(-1))
        #expect(picker.pick == .history(history[1].id))
        #expect(picker.keepsArrow(1))
        #expect(picker.pick == .page(token: 41))

        picker.submitCurrent()

        #expect(!picker.isOpen)
        #expect(events == ["dismiss", "page:41"], "dismiss runs before pick so focus does not snap back")
    }

    @Test func escape_dismissesPickerAndCallsOnDismiss() throws {
        let (_, _, _, picker) = makeFixture()
        let (list, _, _) = try sampleList()
        picker.source = { list }
        var dismissed = 0
        picker.onDismiss = { dismissed += 1 }

        picker.open(address: "https://example.com/docs/start")
        #expect(picker.isOpen)

        picker.cancel()

        #expect(!picker.isOpen)
        #expect(dismissed == 1)
    }

    @Test func clearingPageHistoryWhileOpen_reloadsSectionsInPlace() throws {
        let (_, _, _, picker) = makeFixture()
        let (list, history, _) = try sampleList()
        var current = list
        picker.source = { current }

        picker.open(address: "https://example.com/docs/start")
        let initialCard = try #require(picker.cardView)
        #expect(picker.shownSections.map(\.caption) == ["This Pane", "Open Pages", "Recent"])

        current = PageAddressList(history: history, openPages: [], recent: [], workspace: nil, machine: nil)
        PageHistory(file: nil).clear()

        #expect(picker.isOpen)
        #expect(picker.cardView === initialCard)
        #expect(picker.shownSections.map(\.caption) == ["This Pane"])
    }

    @Test func widthIsCappedAtModalPalette_centeredInWiderPanes_andFlushInNarrowerPanes() throws {
        let (_, _, _, widePicker) = makeFixture(containerWidth: 1000, headerX: 10, headerWidth: 880)
        widePicker.source = { PageAddressList(history: [], openPages: [], recent: [], workspace: nil, machine: nil) }
        widePicker.open(address: "")
        let wideFrame = try #require(widePicker.cardFrame)

        #expect(wideFrame.width == ChromeMetrics.Modal.palette)
        #expect(wideFrame.minX == 10 + (880 - ChromeMetrics.Modal.palette) / 2)
        #expect(wideFrame.maxY == 560 - ChromeMetrics.Spacing.s4)

        let (_, _, _, narrowPicker) = makeFixture(containerWidth: 1000, headerX: 40, headerWidth: 300)
        narrowPicker.source = { PageAddressList(history: [], openPages: [], recent: [], workspace: nil, machine: nil) }
        narrowPicker.open(address: "")
        let narrowFrame = try #require(narrowPicker.cardFrame)

        #expect(narrowFrame.width == 300)
        #expect(narrowFrame.minX == 40)
        #expect(narrowFrame.maxY == 560 - ChromeMetrics.Spacing.s4)
    }

    @Test func boundedHorizontal_handlesSplitPaneOffsetsAndExactCapWidth() {
        let rightPane = ListPopover.boundedHorizontal(
            boundsRect: NSRect(x: 710, y: 560, width: 680, height: 20),
            maxWidth: ChromeMetrics.Modal.palette, containerWidth: 1400)
        #expect(rightPane.width == 560)
        #expect(rightPane.x == 770)

        let exactCap = ListPopover.boundedHorizontal(
            boundsRect: NSRect(x: 10, y: 560, width: 560, height: 20),
            maxWidth: ChromeMetrics.Modal.palette, containerWidth: 580)
        #expect(exactCap.width == 560)
        #expect(exactCap.x == 10)

        let drawer = ListPopover.boundedHorizontal(
            boundsRect: NSRect(x: 574, y: 560, width: 416, height: 20),
            maxWidth: ChromeMetrics.Modal.palette, containerWidth: 1000)
        #expect(drawer.width == 416)
        #expect(drawer.x == 574)
    }
}
