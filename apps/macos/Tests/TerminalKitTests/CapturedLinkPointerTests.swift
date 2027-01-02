import AppKit
import GhosttyKit
import Testing
import ZenTermTestSupport

@testable import TerminalKit

@Suite(.leakChecked)
struct CapturedLinkPointerTests {
    @Test(arguments: [NSEvent.ModifierFlags.command, [.command, .capsLock]])
    func commandAloneLooksForALink(_ flags: NSEvent.ModifierFlags) {
        #expect(CapturedLinkPointer.isCommandAlone(NSEvent.ghosttyMods(flags)))
    }

    @Test(arguments: [
        NSEvent.ModifierFlags(), .shift, [.command, .shift], [.command, .option], [.command, .control],
    ])
    func anyOtherModifiersLeaveTheMouseToTheProgram(_ flags: NSEvent.ModifierFlags) {
        #expect(!CapturedLinkPointer.isCommandAlone(NSEvent.ghosttyMods(flags)))
    }

    @Test(arguments: ["https://example.com/a?b=1", "http://localhost:3000", "HTTPS://EXAMPLE.COM"])
    func aWebLinkIsAnHTTPAddressWithAHost(_ link: String) {
        #expect(WebLink.url(link) != nil)
    }

    @Test(arguments: ["/Users/drew/a.md", "file:///a.md", "mailto:drew@example.com", "https:relative"])
    func anyOtherLinkIsNotAWebLink(_ link: String) {
        #expect(WebLink.url(link) == nil)
    }
}
