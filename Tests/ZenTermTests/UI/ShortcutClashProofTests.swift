import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct ShortcutClashProofTests {
    @Test func aTakenShortcut_namesTheCommandThatWillLoseIt() throws {
        let capturer = FakeKeybindCapturer()
        let capture = ShortcutCapture(capturer: capturer)
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let anchor = NSView(frame: NSRect(x: 20, y: 20, width: 80, height: 20))
        host.addSubview(anchor)
        capture.begin(over: host, near: anchor, ownAction: .closePane, onDismiss: {}, onVerdict: { _ in })

        capturer.feed(try TypedKey.chord("t", .command, keyCode: 17).event())

        #expect(capture.bubble?.errorText == "New Tab will have no shortcut.")
        capture.end()
    }
}
