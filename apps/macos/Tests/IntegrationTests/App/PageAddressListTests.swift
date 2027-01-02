import AppKit
import PageKit
import Testing
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct PageAddressListTests {
    private let workspace = URL(fileURLWithPath: "/Users/me/Dev/app")

    private func entry(_ offset: Int, _ address: String, _ title: String, file: String? = nil) -> PageHistoryEntry {
        PageHistoryEntry(
            offset: offset, url: URL(string: address)!, title: title, file: file.map { URL(fileURLWithPath: $0) })
    }

    private var history: [PageHistoryEntry] {
        [
            entry(1, "http://127.0.0.1:3000/settings", "Settings"),
            entry(0, "https://www.example.com/docs/start", "Getting Started"),
            entry(-1, "https://example.com/", "example.com"),
            entry(
                -2, "http://127.0.0.1:60954/abc/web-pane.md", "web-pane.md",
                file: "/Users/me/Dev/app/specs/web-pane.md"),
        ]
    }

    private var openPages: [PageAddressList.OpenPage] {
        [
            PageAddressList.OpenPage(
                token: 41, title: "Projects", url: URL(string: "http://localhost:3001/projects"), file: nil,
                workspace: "Craftwork", folder: URL(fileURLWithPath: "/Users/me/Dev/craftwork"))
        ]
    }

    private func list() -> PageAddressList {
        PageAddressList(history: history, openPages: openPages, recent: [], workspace: workspace, machine: nil)
    }

    @Test func thisPaneListsItsHistoryInTheOrderGiven_andOpensItHere() {
        let pane = list().sections[0]

        #expect(pane.caption == "This Pane")
        #expect(
            pane.suggestions.map(\.row.title) == ["Settings", "Getting Started", "example.com", "web-pane.md"])
        #expect(pane.suggestions.allSatisfy { $0.trailingSymbol == nil && $0.returnHint?.label == "Open" })
    }

    @Test func aRowShowsTheTitle_overTheAddress_andThePagesChip() {
        let rows = list().sections[0].suggestions.map(\.row)

        #expect(rows[0].subtitle == "localhost:3000/settings")
        #expect(rows[1].subtitle == "example.com/docs/start")
        #expect(rows[1].leading == .process(.web))
        #expect(rows[2].subtitle == nil, "a title that is the whole address shows it once")
        #expect(rows[3].subtitle == "specs/web-pane.md")
    }

    @Test func openPagesListsThePagesElsewhere_andSaysWhichTabTheySwitchTo() {
        let open = list().sections[1]

        #expect(open.caption == "Open Pages")
        #expect(open.suggestions.map(\.row.title) == ["Projects"])
        #expect(open.suggestions[0].row.subtitle == "localhost:3001/projects")
        #expect(open.suggestions[0].trailingSymbol == "arrow.right")
        #expect(open.suggestions[0].returnHint?.label == "Switch to Tab in Craftwork")
    }

    @Test func historyAndOpenPagesUseThePageChips() {
        let url = URL(string: "https://example.com/")!
        let file = URL(fileURLWithPath: "/work/chart")
        let icon = NSImage(size: NSSize(width: 1, height: 1))
        let history = [
            PageHistoryEntry(offset: 0, url: url, title: "Site", favicon: icon),
            PageHistoryEntry(offset: -1, url: file, title: "Chart", file: file, contentType: "image/png"),
        ]
        let openPages = [
            PageAddressList.OpenPage(
                token: 1, title: "Site", url: url, file: nil, favicon: icon, workspace: "", folder: nil),
            PageAddressList.OpenPage(
                token: 2, title: "Chart", url: file, file: file, contentType: "image/png", workspace: "", folder: nil),
        ]
        let list = PageAddressList(history: history, openPages: openPages, recent: [], workspace: nil, machine: nil)
        let siteChip = ProcessIcon.forPage(file: nil, contentType: nil, favicon: icon)
        let fileChip = ProcessIcon.forPage(file: file, contentType: "image/png")

        #expect(
            list.sections.map { $0.suggestions.map(\.row.leading) } == [
                [.process(siteChip), .process(fileChip)],
                [.process(siteChip), .process(fileChip)],
            ])
    }

    @Test func aSectionWithNoRows_isLeftOut() {
        let noneOpen = PageAddressList(history: history, openPages: [], recent: [], workspace: workspace, machine: nil)
        let blank = PageAddressList(history: [], openPages: openPages, recent: [], workspace: workspace, machine: nil)

        #expect(noneOpen.sections.map(\.caption) == ["This Pane"])
        #expect(blank.sections.map(\.caption) == ["Open Pages"])
    }

    @Test func typing_filtersOnTheTitleAndTheFullAddress() {
        var suggestions = FieldSuggestions(highlightsFirstMatch: false)
        suggestions.setSections(list().sections)

        suggestions.query("3001")
        #expect(suggestions.matches.map(\.row.title) == ["Projects"])

        suggestions.query("localhost:3000/settings")
        #expect(suggestions.matches.map(\.row.title) == ["Settings"])

        suggestions.query("getting started")
        #expect(suggestions.matches.map(\.row.title) == ["Getting Started"])

        suggestions.query("example")
        #expect(Set(suggestions.matches.map(\.row.title)) == ["Getting Started", "example.com"])

        suggestions.query("zzzz")
        #expect(!suggestions.isOpen, "typed text that matches no row leaves Return to load it")
    }

    @Test func aRowsPick_isItsHistoryEntryOrItsPane() {
        let history = history
        let list = PageAddressList(
            history: history, openPages: openPages, recent: [], workspace: workspace, machine: nil)
        let rows = list.sections.flatMap(\.suggestions)

        #expect(rows.map(list.pick(of:)) == history.map { .history($0.id) } + [.page(token: 41)])
    }

    @Test func pickingAnOpenPage_focusesItsPane_andLoadsNothing() {
        let page = PageSurface()
        defer { page.end() }
        var focused: [Int] = []

        PageAddressList.take(.page(token: 41), in: page, focusing: { focused.append($0) }, opening: { _ in })

        #expect(focused == [41])
        #expect(!page.hasWebView, "the pick loaded a page")
    }

    @Test func openingAddressPickerInWindow_selectsFullAddress_andPreservesFirstResponderWhileFiltering() async throws {
        let fullURL = "https://www.example.com/docs/start"
        let sample = list()
        try await withBareWindow(size: NSSize(width: 900, height: 600)) { window in
            let contentView = try #require(window.contentView)
            let header = PaneHeader(
                content: .init(
                    process: .web, name: "Getting Started",
                    address: AddressLabel.site(try #require(URL(string: fullURL)))),
                controls: [.back, .reload, .close], onControl: { _ in })
            var ended = 0
            var submitted: [String] = []
            header.onAddressSubmit = { text in
                submitted.append(text)
                return true
            }
            header.onAddressEnd = { ended += 1 }
            header.addressList = { sample }
            contentView.addSubview(header)
            NSLayoutConstraint.activate([
                header.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 10),
                header.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -10),
                header.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 10),
            ])
            contentView.layoutSubtreeIfNeeded()

            header.editAddress()
            let picker = try #require(header.activeAddressPicker)
            let initialCard = try #require(picker.cardView)
            #expect(picker.isOpen)
            #expect(picker.inputField.stringValue == fullURL)
            let editor = try #require(picker.inputField.currentEditor())
            #expect(window.firstResponder === editor)
            #expect(editor.selectedRange == NSRange(location: 0, length: (fullURL as NSString).length))

            picker.type("https://brand-new.test")
            #expect(picker.isOpen)
            #expect(picker.shownRowCount == 0)
            #expect(picker.cardView === initialCard, "filtering updates rows in place")
            #expect(window.firstResponder === picker.inputField.currentEditor(), "zero-match collapse kept focus")

            picker.type("settings")
            #expect(picker.shownRowCount == 1)
            #expect(picker.cardView === initialCard)
            #expect(window.firstResponder === picker.inputField.currentEditor(), "re-expanding kept focus")

            header.editAddress()
            #expect(picker.isOpen, "Edit Address again keeps the picker open")
            #expect(picker.inputField.currentEditor()?.selectedRange == NSRange(location: 0, length: 8))
            #expect(ended == 0)

            let handled = picker.control(
                picker.inputField, textView: try #require(picker.inputField.currentEditor() as? NSTextView),
                doCommandBy: #selector(NSResponder.cancelOperation(_:)))
            #expect(handled)
            #expect(!picker.isOpen)
            #expect(ended == 1)

            header.editAddress()
            picker.type("https://brand-new.test")
            picker.submitCurrent()
            #expect(submitted == ["https://brand-new.test"])
            #expect(!picker.isOpen)
            #expect(ended == 2)
        }
    }

    @Test func losingEditorFocus_closesAddressPickerWithoutRestoringPageFocus() async throws {
        let fullURL = "https://www.example.com/docs/start"
        let sample = list()
        try await withBareWindow(size: NSSize(width: 900, height: 600)) { window in
            let contentView = try #require(window.contentView)
            let otherField = NSTextField(frame: NSRect(x: 10, y: 10, width: 200, height: 24))
            contentView.addSubview(otherField)
            let header = PaneHeader(
                content: .init(
                    process: .web, name: "Getting Started",
                    address: AddressLabel.site(try #require(URL(string: fullURL)))),
                controls: [.back, .reload, .close], onControl: { _ in })
            var ended = 0
            header.onAddressSubmit = { _ in true }
            header.onAddressEnd = { ended += 1 }
            header.addressList = { sample }
            contentView.addSubview(header)
            NSLayoutConstraint.activate([
                header.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 10),
                header.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -10),
                header.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 10),
            ])
            contentView.layoutSubtreeIfNeeded()

            header.editAddress()
            let picker = try #require(header.activeAddressPicker)
            #expect(picker.isOpen)

            window.makeFirstResponder(otherField)

            #expect(!picker.isOpen, "moving focus away closes the picker")
            #expect(ended == 0, "moving focus away must not snap focus back to the old page")
            #expect(window.firstResponder === otherField.currentEditor())
        }
    }

    @Test func openingBlankPageCommand_opensPickerWithEmptyInputAndPlaceholder() async throws {
        try await withBareWindow(size: NSSize(width: 700, height: 600)) { window in
            let contentView = try #require(window.contentView)
            let tab = TabController(initialCWD: nil, makeSurface: { RecordingSurface() })
            defer { tab.shutdown(by: .agent) }
            tab.view.frame = contentView.bounds
            tab.view.autoresizingMask = [.width, .height]
            contentView.addSubview(tab.view)
            tab.start()
            contentView.layoutSubtreeIfNeeded()

            tab.openPage("", toward: .right)
            contentView.layoutSubtreeIfNeeded()

            let pageHeader = try #require(Self.headers(in: tab.view).first { $0.holdsAddress })
            let picker = try #require(pageHeader.activeAddressPicker)
            #expect(picker.isOpen)
            #expect(picker.inputField.stringValue == "")
            #expect(picker.inputField.placeholderAttributedString?.string == AddressPicker.placeholder)
            #expect(window.firstResponder === picker.inputField.currentEditor())

            let pageToken = try #require(tab.pageHandles.first?.token)
            let terminal = try #require(tab.paneHandles.first { $0.surface != nil }?.surface as? RecordingSurface)
            tab.close(pane: pageToken, by: .agent)
            contentView.layoutSubtreeIfNeeded()

            #expect(!picker.isOpen)
            #expect(window.firstResponder === terminal.view, "closing the page refocuses the surviving terminal")
        }
    }

    private static func headers(in view: NSView) -> [PaneHeader] {
        (view as? PaneHeader).map { [$0] } ?? view.subviews.flatMap(headers(in:))
    }

}
