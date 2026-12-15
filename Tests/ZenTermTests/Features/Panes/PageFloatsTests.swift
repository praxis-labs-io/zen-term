import AppKit
import PaneKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .scopedAppConfig)
@MainActor
final class PageFloatsTests {
    private let host = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
    private lazy var floats = PageFloats(
        host: host, folders: nil, workspace: nil, favicons: nil, machine: { .thisMac })

    isolated deinit {
        floats.shutdown()
    }

    @Test func aThemeChangeReachesAWebFloatsTheme() throws {
        let token = floats.open("about:blank", cwd: nil, record: PaneRecord())
        let page = try #require(floats.handles.first { $0.token == token }?.content.page)
        #expect(page.theme == PageTheme.variables(), "a new web float took no theme")
        var terminal = Theme.zenInk
        terminal.background = TerminalColor(red: 250, green: 248, blue: 240)
        terminal.foreground = TerminalColor(red: 20, green: 20, blue: 30)
        Theme.setCurrentForTesting(AppTheme(terminal: terminal))

        host.reapplyThemeTree()

        #expect(page.theme["--zen-background"] == Theme.current.chrome.background.hex)
        #expect(page.theme == PageTheme.variables(), "the theme change never reached the web float")
    }
}
