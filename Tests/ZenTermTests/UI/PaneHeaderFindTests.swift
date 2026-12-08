import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

// What find does to a pane header's chip, title and controls, with no window.
@Suite(.leakChecked)
@MainActor
struct PaneHeaderFindTests {
    private let header: PaneHeader = {
        let header = PaneHeader(
            content: PaneHeader.Content(process: .shell, name: "zsh", path: "~/Dev/zen-term"),
            controls: [.splitHorizontal, .splitVertical, .focusMode, .close], onControl: { _ in })
        header.isActive = true
        return header
    }()

    @Test func findTakesTheRowAndTheChip() {
        header.isFinding = true

        #expect(header.chipForTesting == ProcessIcon.find.active)
        #expect(!header.showsTitleAndControlsForTesting)
    }

    @Test func closingFindGivesTheHeaderBackItsChipTitleAndControls() {
        #expect(header.showsTitleAndControlsForTesting, "premise: an active header shows its title and controls")
        header.isFinding = true

        header.isFinding = false

        #expect(header.chipForTesting == header.processForTesting)
        #expect(header.showsTitleAndControlsForTesting)
    }
}
