import AppKit
import Testing
import ZenTermTestSupport

@testable import TerminalKit

// What VoiceOver reads from a live surface: its value, the visible range and the selection.
@MainActor
@Suite(.serialized, .leakChecked)
final class GhosttyHostViewAccessibilityTests: SurfaceHostSuite {
    @Test func hostViewIsAnAccessibleTextArea() {
        let view = GhosttyHostView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let isElement = view.isAccessibilityElement()
        let role = view.accessibilityRole()
        let help = view.accessibilityHelp()
        #expect(isElement)
        #expect(role == .textArea)
        #expect(help == "Terminal content area")
    }

    @Test func pointerLessViewAnswersEmpty() {
        let view = GhosttyHostView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let value = view.accessibilityValue() as? String
        let count = view.accessibilityNumberOfCharacters()
        let selected = view.accessibilitySelectedText()
        #expect(value == "")
        #expect(count == 0)
        #expect(selected == nil)
    }

    @Test func stringForRangeToleratesHostileRanges() {
        let view = GhosttyHostView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let notFound = view.accessibilityString(for: NSRange(location: NSNotFound, length: 1))
        let overflowing = view.accessibilityString(for: NSRange(location: 1, length: Int.max))
        let attributed = view.accessibilityAttributedString(for: NSRange(location: NSNotFound, length: 1))
        #expect(notFound == nil)
        #expect(overflowing == nil)
        #expect(attributed == nil)
    }

    @Test func screenContentsFlowThroughTheAccessibilityAPI() async throws {
        let (_, hostView) = try await startSurface(
            printing: "printf 'zen-a11y-first\\nzen-a11y-second\\n'", until: "zen-a11y-second")
        let value = hostView.accessibilityValue() as? String
        let contents = try #require(value)
        #expect(
            contents.contains("zen-a11y-first"),
            "accessibilityValue never showed the shell's output; got \(contents.debugDescription)")

        let nsContents = contents as NSString
        let count = hostView.accessibilityNumberOfCharacters()
        #expect(count == nsContents.length)
        let markerRange = nsContents.range(of: "zen-a11y-second")
        let marker = hostView.accessibilityString(for: markerRange)
        #expect(marker == "zen-a11y-second")

        let firstLine = hostView.accessibilityLine(for: nsContents.range(of: "zen-a11y-first").location)
        let secondLine = hostView.accessibilityLine(for: markerRange.location)
        #expect(secondLine > firstLine)

        let attributedMarker = hostView.accessibilityAttributedString(for: markerRange)
        let attributed = try #require(attributedMarker)
        #expect(
            attributed.attribute(.font, at: 0, effectiveRange: nil) != nil,
            "the attributed accessibility string must carry the terminal font")
    }

    @Test func visibleRangeIsTheViewportWhileTheValueKeepsTheHistory() async throws {
        let (surface, hostView) = try await startSurface(printing: "seq -f 'zen-row-%03g' 1 200", until: "zen-row-200")
        let value = hostView.accessibilityValue() as? String
        let contents = try #require(value)
        #expect(contents.contains("zen-row-001"), "the value must keep the scrollback")

        let atBottom = hostView.accessibilityVisibleCharacterRange()
        let bottomString = hostView.accessibilityString(for: atBottom)
        let bottomText = try #require(bottomString)
        let count = hostView.accessibilityNumberOfCharacters()
        #expect(atBottom.length < count)
        #expect(bottomText.contains("zen-row-200"), "got \(bottomText.debugDescription)")
        #expect(!bottomText.contains("zen-row-001"), "got \(bottomText.debugDescription)")
        #expect(bottomText.hasPrefix("zen-row-"), "the range must start a row; got \(bottomText.debugDescription)")

        let surfaceGrid = surface.grid
        let grid = try #require(surfaceGrid)
        surface.scroll(.top)
        await waitUntil("the viewport to scroll back", timeout: .seconds(5)) { grid.viewportTop == 0 }
        let atTop = hostView.accessibilityVisibleCharacterRange()
        let topString = hostView.accessibilityString(for: atTop)
        let topText = try #require(topString)
        #expect(atTop.location == 0)
        #expect(topText.contains("zen-row-001\n"), "got \(topText.debugDescription)")
        #expect(!topText.contains("zen-row-200"), "got \(topText.debugDescription)")
    }

    @Test func selectedRangeIndexesTheValueInScrollback() async throws {
        let (surface, hostView) = try await startSurface(printing: "seq -f 'zen-row-%03g' 1 200", until: "zen-row-200")
        let surfaceGrid = surface.grid
        let grid = try #require(surfaceGrid)
        let row = try #require(
            (0..<grid.rowCount).first { index in
                grid.row(index)?.cells.prefix(11).map(\.text).joined() == "zen-row-050"
            })
        grid.setSelection(TerminalGridPoint(row: row, column: 0)...TerminalGridPoint(row: row, column: 10))

        let selected = hostView.accessibilitySelectedTextRange()
        let selectedString = hostView.accessibilityString(for: selected)
        let selectedText = hostView.accessibilitySelectedText()
        #expect(selectedString == "zen-row-050")
        #expect(selectedText == "zen-row-050")
    }

    private func startSurface(
        printing script: String, until marker: String
    ) async throws -> (GhosttySurface, GhosttyHostView) {
        let surface = mount(GhosttySurface())
        surface.start(TerminalSurfaceConfig(command: "/bin/sh", args: ["-c", "\(script); sleep 100"]))
        try requireStarted(surface)
        let host = surface.view as? GhosttyHostView
        let hostView = try #require(host)
        await waitUntil("the shell to print \(marker.debugDescription)", timeout: .seconds(30)) {
            hostView.accessibilitySnapshotCache = nil
            return ((hostView.accessibilityValue() as? String) ?? "").contains(marker)
        }
        return (surface, hostView)
    }
}
