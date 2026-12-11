import AppKit
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .reducedMotion)
@MainActor
final class RenameOverlayTests {
    private var submitted: [String] = []
    private var cancelCount = 0
    private lazy var overlay = RenameOverlay(
        title: "Rename Workspace", current: "build", placeholder: "zsh",
        onSubmit: { [weak self] name in self?.submitted.append(name) },
        onCancel: { [weak self] in self?.cancelCount += 1 })

    @Test func returnWhileDismissing_doesNotSubmit() throws {
        overlay.animateOut {}

        let enter = try #require(overlay.nameFieldForTesting.onEnter)
        enter()

        #expect(submitted.isEmpty)
    }

    @Test func return_submitsTheTrimmedText() throws {
        overlay.nameFieldForTesting.setText("  api  ")

        let enter = try #require(overlay.nameFieldForTesting.onEnter)
        enter()

        #expect(submitted == ["api"])
        #expect(cancelCount == 0)
    }

    @Test func footer_namesReturnAndEscape() throws {
        let footer = try #require(descendants(of: overlay).compactMap { $0 as? HintFooter }.first)

        #expect(descendants(of: footer).compactMap { ($0 as? NSTextField)?.stringValue } == ["Save", "Cancel"])
        #expect(descendants(of: footer).compactMap { $0 as? KeycapView }.map(\.shortcut) == ["⏎", "⎋"])
        #expect(descendants(of: overlay).compactMap { $0 as? AppButton }.isEmpty, "no buttons")
    }

    @Test func header_showsTheTitleItWasGiven() throws {
        let header = try #require(descendants(of: overlay).compactMap { $0 as? ModalHeader }.first)

        #expect(descendants(of: header).compactMap { ($0 as? NSTextField)?.stringValue } == ["Rename Workspace"])
    }

    @Test func field_holdsTheCurrentName_overThePlaceholder() {
        #expect(overlay.nameFieldForTesting.text == "build")
        #expect(overlay.nameFieldForTesting.placeholder == "zsh")
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }
}
