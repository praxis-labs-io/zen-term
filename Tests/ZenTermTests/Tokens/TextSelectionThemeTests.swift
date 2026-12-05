import AppKit
import XCTest

@testable import ZenTerm

final class TextSelectionThemeTests: WindowTestCase {
    private func mount(_ views: [NSView], in window: NSWindow) throws {
        let content = try XCTUnwrap(window.contentView)
        var top = content.topAnchor
        for view in views {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 10),
                view.widthAnchor.constraint(equalToConstant: 300),
                view.topAnchor.constraint(equalTo: top, constant: 10),
            ])
            top = view.bottomAnchor
        }
        content.layoutSubtreeIfNeeded()
    }

    func test_hostWindow_editsFieldsWithTheThemedEditor() throws {
        let window = HostWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400))
        let box = FieldBox(placeholder: "Name")
        try mount([box], in: window)

        XCTAssertTrue(window.makeFirstResponder(box.field))

        XCTAssertTrue(box.field.currentEditor() is ChromeTextView, "a field edits with AppKit's untinted editor")
    }

    func test_hostWindow_selectsInASelectableLabelWithTheThemedEditor() throws {
        let window = HostWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400))
        let label = NSTextField(wrappingLabelWithString: "Connection refused by the host")
        try mount([label], in: window)
        XCTAssertTrue(label.isSelectable)

        label.selectText(nil)

        let editor = try XCTUnwrap(
            window.firstResponder as? ChromeTextView, "a selectable label selects with AppKit's untinted editor")
        XCTAssertEqual(editor.string, label.stringValue, "the click did not start a selection in the label")
    }
}
