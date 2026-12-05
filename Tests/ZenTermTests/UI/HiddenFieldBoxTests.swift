import AppKit
import XCTest

@testable import ZenTerm

final class HiddenFieldBoxTests: WindowTestCase {
    func test_aFieldBoxHidingItsText_typesSecurely_andSubmitsOnReturn() throws {
        let window = HostWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 120))
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        let box = FieldBox(placeholder: "Password", hidesText: true)
        var entered = 0
        box.onEnter = { entered += 1 }
        let content = try XCTUnwrap(window.contentView)
        content.addSubview(box)
        NSLayoutConstraint.activate([
            box.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 10),
            box.widthAnchor.constraint(equalToConstant: 160),
            box.topAnchor.constraint(equalTo: content.topAnchor, constant: 10),
        ])
        content.layoutSubtreeIfNeeded()

        XCTAssertTrue(window.makeFirstResponder(box.field))
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
        XCTAssertTrue(editor.delegate === box.field)
        XCTAssertTrue(box.field.cell is NSSecureTextFieldCell, "the field must be a secure one, not a plain one")
        editor.insertText("s3cret", replacementRange: NSRange(location: NSNotFound, length: 0))
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))

        XCTAssertEqual(box.text, "s3cret")
        XCTAssertEqual(entered, 1)
        XCTAssertFalse(FieldBox(placeholder: "Name").field.cell is NSSecureTextFieldCell)
    }
}
