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
}
