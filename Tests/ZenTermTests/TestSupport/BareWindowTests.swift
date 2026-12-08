import AppKit
import Testing
import ZenTermTestSupport

@Suite(.leakChecked)
struct BareWindowTests {
    @Test func theWindowStaysOffScreenAndClosesWithItsScope() async {
        var closed = false
        var window: NSWindow?
        let token = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: nil, queue: nil
        ) { note in if note.object as? NSWindow === window { closed = true } }
        defer { NotificationCenter.default.removeObserver(token) }

        await withBareWindow { bare in
            window = bare
            #expect(!bare.isVisible)
            #expect(!closed)
        }

        #expect(closed)
    }
}
