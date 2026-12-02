import AppKit
import XCTest

@testable import TerminalKit

final class GhosttyHostViewAccessibilityTests: XCTestCase {
    func test_hostViewIsAnAccessibleTextArea() {
        let view = GhosttyHostView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        XCTAssertTrue(view.isAccessibilityElement())
        XCTAssertEqual(view.accessibilityRole(), .textArea)
        XCTAssertEqual(view.accessibilityHelp(), "Terminal content area")
    }

    func test_pointerLessViewAnswersEmpty() {
        let view = GhosttyHostView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        XCTAssertEqual(view.accessibilityValue() as? String, "")
        XCTAssertEqual(view.accessibilityNumberOfCharacters(), 0)
        XCTAssertNil(view.accessibilitySelectedText())
    }

    func test_stringForRangeToleratesHostileRanges() {
        let view = GhosttyHostView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        XCTAssertNil(view.accessibilityString(for: NSRange(location: NSNotFound, length: 1)))
        XCTAssertNil(view.accessibilityString(for: NSRange(location: 1, length: Int.max)))
        XCTAssertNil(view.accessibilityAttributedString(for: NSRange(location: NSNotFound, length: 1)))
    }

    func test_screenContentsFlowThroughTheAccessibilityAPI() throws {
        let (surface, hostView, window) = try startSurface(
            printing: "printf 'zen-a11y-first\\nzen-a11y-second\\n'", until: "zen-a11y-second")
        defer { stop(surface, window) }
        let contents = try XCTUnwrap(hostView.accessibilityValue() as? String)
        XCTAssertTrue(
            contents.contains("zen-a11y-first"),
            "accessibilityValue never showed the shell's output; got \(contents.debugDescription)")

        let nsContents = contents as NSString
        XCTAssertEqual(hostView.accessibilityNumberOfCharacters(), nsContents.length)
        let markerRange = nsContents.range(of: "zen-a11y-second")
        XCTAssertEqual(hostView.accessibilityString(for: markerRange), "zen-a11y-second")

        let firstLine = hostView.accessibilityLine(for: nsContents.range(of: "zen-a11y-first").location)
        let secondLine = hostView.accessibilityLine(for: markerRange.location)
        XCTAssertGreaterThan(secondLine, firstLine)

        let attributed = try XCTUnwrap(hostView.accessibilityAttributedString(for: markerRange))
        XCTAssertNotNil(
            attributed.attribute(.font, at: 0, effectiveRange: nil),
            "the attributed accessibility string must carry the terminal font")
    }

    func test_visibleRangeIsTheViewportWhileTheValueKeepsTheHistory() throws {
        let (surface, hostView, window) = try startSurface(
            printing: "seq -f 'zen-row-%03g' 1 200", until: "zen-row-200")
        defer { stop(surface, window) }
        let contents = try XCTUnwrap(hostView.accessibilityValue() as? String)
        XCTAssertTrue(contents.contains("zen-row-001"), "the value must keep the scrollback")

        let atBottom = hostView.accessibilityVisibleCharacterRange()
        let bottomText = try XCTUnwrap(hostView.accessibilityString(for: atBottom))
        XCTAssertLessThan(atBottom.length, hostView.accessibilityNumberOfCharacters())
        XCTAssertTrue(bottomText.contains("zen-row-200"), "got \(bottomText.debugDescription)")
        XCTAssertFalse(bottomText.contains("zen-row-001"), "got \(bottomText.debugDescription)")
        XCTAssertTrue(
            bottomText.hasPrefix("zen-row-"), "the range must start a row; got \(bottomText.debugDescription)")

        surface.scroll(.top)
        let atTop = hostView.accessibilityVisibleCharacterRange()
        let topText = try XCTUnwrap(hostView.accessibilityString(for: atTop))
        XCTAssertEqual(atTop.location, 0)
        XCTAssertTrue(topText.contains("zen-row-001\n"), "got \(topText.debugDescription)")
        XCTAssertFalse(topText.contains("zen-row-200"), "got \(topText.debugDescription)")
    }

    func test_linesAndLineRangesIndexTheValue() throws {
        let (surface, hostView, window) = try startSurface(
            printing: "seq -f 'zen-row-%03g' 1 200", until: "zen-row-200")
        defer { stop(surface, window) }
        let contents = try XCTUnwrap(hostView.accessibilityValue() as? String) as NSString
        let first = contents.range(of: "zen-row-001")
        let target = contents.range(of: "zen-row-150")
        let firstLine = hostView.accessibilityLine(for: first.location)

        XCTAssertEqual(hostView.accessibilityLine(for: target.location), firstLine + 149)
        XCTAssertEqual(hostView.accessibilityLine(for: NSMaxRange(target)), firstLine + 149)
        XCTAssertEqual(
            hostView.accessibilityRange(forLine: firstLine + 149),
            NSRange(location: target.location, length: target.length + 1))
        XCTAssertEqual(hostView.accessibilityRange(forLine: -1).location, NSNotFound)
    }

    private func startSurface(
        printing script: String, until marker: String
    ) throws -> (GhosttySurface, GhosttyHostView, NSWindow) {
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: 800, height: 600),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.orderFront(nil)
        window.isReleasedWhenClosed = false

        let surface = GhosttySurface()
        surface.view.frame = NSRect(x: 0, y: 0, width: 780, height: 560)
        window.contentView?.addSubview(surface.view)
        surface.start(TerminalSurfaceConfig(command: "/bin/sh", args: ["-c", "\(script); sleep 100"]))
        guard surface.surfacePtr != nil, let hostView = surface.view as? GhosttyHostView else {
            stop(surface, window)
            throw XCTSkip("ghostty_surface_new failed")
        }

        let deadline = Date().addingTimeInterval(30)
        while Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            hostView.accessibilitySnapshotCache = nil
            if ((hostView.accessibilityValue() as? String) ?? "").contains(marker) { break }
        }
        return (surface, hostView, window)
    }

    private func stop(_ surface: GhosttySurface, _ window: NSWindow) {
        surface.view.removeFromSuperview()
        surface.terminate()
        window.close()
    }
}
