import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct PaneHeaderTests {
    private func header(controls: [PaneHeader.Control]) -> PaneHeader {
        PaneHeader(
            content: PaneHeader.Content(process: .shell, name: "zsh", path: "~/Dev/zen-term"), controls: controls
        ) { _ in }
    }

    @Test func aControlsTooltip_namesItsCommandAndShortcut() throws {
        let header = header(controls: [.splitHorizontal, .splitVertical, .focusMode, .close])
        let split = try #require(header.buttonForTesting(.splitVertical))
        #expect(split.tooltipLabelForTesting == CommandCatalog.spec(for: .splitVertical).title)
        #expect(split.tooltipShortcutForTesting == CommandCatalog.spec(for: .splitVertical).shortcut)
    }

    @Test func aFloatsClose_endsItsProgram_soItOffersNoHideShortcut() throws {
        let header = header(controls: [.minimize, .end])
        let minimize = try #require(header.buttonForTesting(.minimize))
        let end = try #require(header.buttonForTesting(.end))
        #expect(
            minimize.tooltipShortcutForTesting == CommandCatalog.spec(for: .closePane).shortcut, "⌘W hides a float")
        #expect(end.tooltipShortcutForTesting == nil, "nothing on the keyboard ends a float's program")
        #expect(end.tooltipLabelForTesting == "Close")
    }

    @Test func scratchsHideButton_offersScratchsToggleShortcut() throws {
        let hide = try #require(header(controls: [.hideScratch, .end]).buttonForTesting(.hideScratch))
        #expect(
            hide.tooltipShortcutForTesting == CommandCatalog.spec(for: .toggleToolFloat(ToolFloat.scratch.id)).shortcut)
        #expect(hide.tooltipLabelForTesting == "Hide Scratch")
    }

    @Test func aToolFloatsHeader_hasNoPath() {
        let header = header(controls: [.minimize, .end])
        header.content = PaneHeader.Content(process: .tool, name: "Zen Octo", path: nil)
        #expect(header.nameForTesting == "Zen Octo")
        #expect(header.pathForTesting == nil)
    }

    private func webHeader(_ address: HeaderAddress, name: String = "Example Domain") -> PaneHeader {
        let header = PaneHeader(
            content: PaneHeader.Content(process: .web, name: name, address: address), controls: [.reload]
        ) { _ in }
        header.onAddressSubmit = { _ in true }
        return header
    }

    @Test func aWebPanesAddress_isAField_atRestFill_andATerminalsPathIsNot() throws {
        let web = webHeader(HeaderAddress.site(try #require(URL(string: "https://example.com/docs"))))
        #expect(web.addressFieldForTesting.isField)
        #expect(web.addressFieldForTesting.fillForTesting == Theme.current.chrome.fill(.rest).cgColor)
        #expect(web.pathForTesting == "example.com/docs")
        let terminal = header(controls: [.close])
        #expect(!terminal.addressFieldForTesting.isField)
        #expect(terminal.addressFieldForTesting.glyphForTesting == nil)
    }

    @Test func aWebPanesField_leadsWithItsGlyph_andEndsWithItsBadge() throws {
        let secure = webHeader(HeaderAddress.site(try #require(URL(string: "https://example.com"))))
        #expect(secure.addressFieldForTesting.glyphForTesting == HeaderAddress.Glyph.secure.symbol)
        #expect(secure.addressFieldForTesting.badgeForTesting == nil)
        let plain = webHeader(HeaderAddress.site(try #require(URL(string: "http://example.com"))))
        #expect(plain.addressFieldForTesting.glyphForTesting == nil)
        #expect(plain.addressFieldForTesting.badgeForTesting == "Not Secure")
    }

    @Test func aHeaderWithNoName_givesTheRowToTheAddress() {
        let address = HeaderAddress.of(
            nil, file: URL(fileURLWithPath: "/tmp/notes.md"), workspace: nil, home: URL(fileURLWithPath: "/Users/me"))
        #expect(!webHeader(address, name: "").showsNameForTesting)
        #expect(webHeader(address).showsNameForTesting)
    }
}
