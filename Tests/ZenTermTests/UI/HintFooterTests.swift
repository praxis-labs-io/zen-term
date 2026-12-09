import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct HintFooterTests {
    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func labels(in footer: HintFooter) -> [NSTextField] {
        descendants(of: footer).compactMap { $0 as? NSTextField }
            .filter { ["Save", "Cancel"].contains($0.stringValue) }
    }

    private func makeFooter() -> HintFooter {
        let footer = HintFooter([.init(keys: "⏎", label: "Save"), .init(keys: "⎋", label: "Cancel")])
        footer.frame = NSRect(x: 0, y: 0, width: 380, height: 80)
        footer.layoutSubtreeIfNeeded()
        return footer
    }

    @Test func showsAKeycapAndLabelPerHint() {
        let footer = makeFooter()

        #expect(labels(in: footer).map(\.stringValue) == ["Save", "Cancel"])
        #expect(descendants(of: footer).compactMap { $0 as? KeycapView }.map(\.shortcut) == ["⏎", "⎋"])
    }

    @Test func thePalette_showsItsHintsThroughTheSharedFooter() throws {
        let overlay = CommandPaletteOverlay(
            commands: { [PaletteCommand(title: "New Tab", shortcut: "⌘T", category: .tabs, chord: .newTab)] },
            onRun: { _ in }, onDismiss: {})
        overlay.translatesAutoresizingMaskIntoConstraints = true
        overlay.frame = NSRect(x: 0, y: 0, width: 700, height: 500)
        overlay.layoutSubtreeIfNeeded()

        let footer = try #require(descendants(of: overlay).compactMap { $0 as? HintFooter }.first)

        #expect(footer.hints == [HintFooter.Hint(keys: "⏎", label: "Run")], "no move or close hints")
    }
}
