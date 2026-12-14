import AppKit
import Testing
import ZenTermTestSupport

@testable import TerminalKit

// What VoiceOver reads from a live surface: its value, the visible range and the selection.
@MainActor
@Suite(.serialized, .leakChecked)
final class GhosttyHostViewAccessibilityTests: SurfaceHostSuite {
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
