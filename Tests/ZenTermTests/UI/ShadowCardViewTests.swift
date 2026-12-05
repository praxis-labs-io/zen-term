import AppKit
import XCTest

@testable import ZenTerm

final class ShadowCardViewTests: WindowTestCase {
    private var window: NSWindow!

    override func tearDown() {
        window = nil
        super.tearDown()
    }

    private func mount(_ card: ShadowCardView, size: NSSize) {
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
            styleMask: [.borderless], backing: .buffered, defer: false)
        card.wantsLayer = true
        card.layer?.cornerRadius = 12
        window.contentView?.addSubview(card)
        card.frame = NSRect(origin: .zero, size: size)
        card.layoutSubtreeIfNeeded()
    }

    func test_degenerateFrame_clampsRadiusWithoutTrapping() {
        let card = ShadowCardView()
        mount(card, size: NSSize(width: 8, height: 8))
        XCTAssertNotNil(card.layer?.shadowPath)
    }
}
