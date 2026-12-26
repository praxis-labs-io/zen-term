import AppKit
import PageKit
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

    @Test func aThemeChangeReachesAPageFloatsTheme() throws {
        let token = floats.open(.init(address: "about:blank"), cwd: nil)
        let page = try #require(floats.handles.first { $0.token == token }?.content.page)
        #expect(page.theme == PageTheme.variables(), "a new page float took no theme")
        var terminal = Theme.zenInk
        terminal.background = TerminalColor(red: 250, green: 248, blue: 240)
        terminal.foreground = TerminalColor(red: 20, green: 20, blue: 30)
        Theme.setCurrentForTesting(AppTheme(terminal: terminal))

        host.reapplyThemeTree()

        #expect(page.theme["--zen-background"] == Theme.current.chrome.background.hex)
        #expect(page.theme == PageTheme.variables(), "the theme change never reached the page float")
    }

    @Test func aPageFloatHeader_hidesBackWithNoHistory_andOmitsForward() throws {
        let token = floats.open(.init(address: "about:blank"), cwd: nil)
        let page = try #require(floats.handles.first { $0.token == token }?.content.page)
        let header = try #require(host.subviews.compactMap { $0 as? SurfaceFloatOverlay }.last?.header)

        #expect(header.controlsForTesting == [.back, .reload, .end])
        #expect(header.visibleControlsForTesting == [.reload, .end])
        #expect(header.buttonForTesting(.back)?.isHidden == true)
        #expect(header.buttonForTesting(.back)?.isEnabled == false)

        header.setEnabled(true, .back)
        #expect(header.visibleControlsForTesting == [.back, .reload, .end])

        floats.pageDidChange(page)
        #expect(header.visibleControlsForTesting == [.reload, .end])
        #expect(header.buttonForTesting(.back)?.isHidden == true)
    }

    @Test func aPageFloatsLinkOpensInANewTabAndNeverBesideIt() throws {
        _ = floats.open(.init(address: "about:blank"), cwd: nil)
        let page = try #require(floats.handles.first?.content.page)
        let link = try #require(URL(string: "https://example.com/next"))
        var opened: [URL] = []
        floats.onOpenLinkInNewTab = { opened.append($0) }

        floats.page(page, open: link, in: .newTab)

        #expect(opened == [link])
        #expect(!floats.pageCanOpenBeside(page))
    }
}
