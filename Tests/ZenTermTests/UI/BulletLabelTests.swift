import AppKit
import XCTest

@testable import ZenTerm

final class BulletLabelTests: XCTestCase {
    func test_aWrappedLine_startsAtTheText_notUnderTheBullet() throws {
        let note = Array(repeating: "Floats reopen at size", count: 6).joined(separator: " ")
        let label = BulletLabel(note, font: ChromeType.font(.body), color: .labelColor)
        let storage = NSTextStorage(attributedString: label.attributedStringValue)
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 160, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)

        var firstLine = NSRange()
        layout.lineFragmentRect(forGlyphAt: 0, effectiveRange: &firstLine)
        XCTAssertLessThan(NSMaxRange(firstLine), layout.numberOfGlyphs, "premise: the note wraps")
        let textStart = layout.location(forGlyphAt: (BulletLabel.marker as NSString).length).x
        let wrappedStart = layout.location(forGlyphAt: NSMaxRange(firstLine)).x

        XCTAssertGreaterThan(textStart, 0)
        XCTAssertEqual(wrappedStart, textStart, accuracy: 0.5)
    }
}
