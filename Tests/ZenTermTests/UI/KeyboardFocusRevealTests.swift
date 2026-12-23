import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
@Suite(.leakChecked)
struct KeyboardFocusRevealTests {
    private let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 200, height: 50))
    private let rows: [NSView]

    init() {
        let document = FlippedView(frame: NSRect(x: 0, y: 0, width: 200, height: 600))
        rows = (0..<20).map { NSView(frame: NSRect(x: 0, y: CGFloat($0) * 30, width: 200, height: 30)) }
        rows.forEach(document.addSubview)
        scroll.documentView = document
    }

    @Test func aRowTheSettledListWillShow_isNotScrolledTo() {
        KeyboardFocus.reveal(rows[2], among: rows, in: 320)

        #expect(scroll.contentView.bounds.minY == 0)
    }

    @Test func aRowPastTheSettledList_isScrolledTo() {
        KeyboardFocus.reveal(rows[15], among: rows, in: 320)

        #expect(scroll.contentView.bounds.minY > 0)
    }

    @Test func aRowPastAListThatIsNotResizing_isScrolledTo() {
        KeyboardFocus.reveal(rows[2], among: rows)

        #expect(scroll.contentView.bounds.minY > 0)
    }
}
