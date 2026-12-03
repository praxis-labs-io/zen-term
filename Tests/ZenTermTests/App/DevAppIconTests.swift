import AppKit
import XCTest

@testable import ZenTerm

@MainActor
final class DevAppIconTests: XCTestCase {
    private func render(_ draw: (NSRect) -> Void) throws -> NSBitmapImageRep {
        let bitmap = try XCTUnwrap(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        draw(NSRect(x: 0, y: 0, width: 64, height: 64))
        NSGraphicsContext.restoreGraphicsState()
        return bitmap
    }

    func test_anUnbundledBuild_getsTheMark_inTheAccent() throws {
        let icon = try XCTUnwrap(AppDelegate.devIcon(for: URL(fileURLWithPath: "/repo/.build/debug")))
        XCTAssertFalse(icon.isTemplate, "a template icon draws black in the Dock")

        let bitmap = try render { icon.draw(in: $0) }
        let inked = (0..<bitmap.pixelsHigh).lazy.flatMap { y in
            (0..<bitmap.pixelsWide).lazy.compactMap { x in bitmap.colorAt(x: x, y: y) }
        }.first { $0.alphaComponent > 0.99 }
        let ink = try XCTUnwrap(inked, "the mark drew nothing")
        let accent = try XCTUnwrap(
            render {
                Theme.current.chrome.accent.nsColor.set(); $0.fill()
            }.colorAt(x: 0, y: 0))
        XCTAssertEqual(ink.redComponent, accent.redComponent, accuracy: 0.02)
        XCTAssertEqual(ink.greenComponent, accent.greenComponent, accuracy: 0.02)
        XCTAssertEqual(ink.blueComponent, accent.blueComponent, accuracy: 0.02)
    }

    func test_anAppBundle_keepsItsOwnIcon() {
        XCTAssertNil(AppDelegate.devIcon(for: URL(fileURLWithPath: "/Applications/ZenTerm.app")))
    }
}
