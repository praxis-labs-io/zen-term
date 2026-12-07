import AppKit
import ControlProtocol
import Testing

@testable import ZenTerm

@MainActor
struct WindowlessAppTests {
    @Test func closingTheLastWindowLeavesTheAppRunning() {
        #expect(!AppDelegate().applicationShouldTerminateAfterLastWindowClosed(NSApplication.shared))
    }

    @Test func terminatingWithNoWindowsStillWaitsForTheSweep() {
        let reply = AppDelegate().applicationShouldTerminate(NSApplication.shared)
        NSApplication.shared.reply(toApplicationShouldTerminate: false)
        #expect(reply == .terminateLater, "quit with no windows must wait for the in-flight sweep, not exit at once")
    }

    @Test func listAnswersWithNoWindowOpen() throws {
        let reply = respond(.list)
        guard case .success(let payload) = reply else {
            Issue.record("list failed: \(reply)")
            return
        }
        #expect(try #require(payload as? ListResult).windows.isEmpty)
    }

    @Test func theNewWindowActionRunsWithNoWindowOpen() {
        var ran: [KeyInterceptor.ReservedChord] = []
        let reply = respond(.action, ControlArgs(name: "new_window")) { ran.append($0) }
        guard case .success = reply else {
            Issue.record("new_window failed: \(reply)")
            return
        }
        #expect(ran == [.newWindow])
    }

    @Test func anyOtherActionWithNoWindowOpenIsNotFound() {
        var ran: [KeyInterceptor.ReservedChord] = []
        let reply = respond(.action, ControlArgs(name: "toggle_sidebar")) { ran.append($0) }
        guard case .failure(let error) = reply else {
            Issue.record("toggle_sidebar ran: \(reply)")
            return
        }
        #expect(error == .noWindow)
        #expect(ran.isEmpty)
    }

    @Test func theMenuBarMenuOpensAWindowAndQuits() {
        _ = NSApplication.shared
        var opened = 0
        let presence = MenuBarPresence { opened += 1 }
        let menu = presence.menu()
        #expect(menu.items.map(\.title) == ["Open ZenTerm", "", "Quit ZenTerm", "Quit and End Programs"])

        menu.performActionForItem(at: 0)

        #expect(opened == 1)
        #expect(menu.items[2].action == #selector(NSApplication.terminate(_:)))
        #expect(menu.items[2].keyEquivalent == "q")
        #expect(menu.items[3].action == #selector(AppDelegate.quitAndEndPrograms(_:)))
        #expect(menu.items[3].target == nil, "the item reaches the app delegate through the responder chain")
        withExtendedLifetime(presence) {}
    }

    @Test func quitAndEndProgramsInBothMenusReachesTheAppDelegate() throws {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        let savedDelegate = app.delegate
        let savedMenu = app.mainMenu
        defer {
            app.delegate = savedDelegate
            app.mainMenu = savedMenu
        }
        app.delegate = delegate
        MainMenu.install()
        let presence = MenuBarPresence {}
        let appMenuItem = try #require(
            app.mainMenu?.items.first?.submenu?.items.first { $0.title == "Quit and End Programs" })
        let menuBarItem = try #require(presence.menu().items.first { $0.title == "Quit and End Programs" })

        for item in [appMenuItem, menuBarItem] {
            let action = try #require(item.action)
            #expect(app.target(forAction: action, to: item.target, from: item) as AnyObject? === delegate)
        }
        withExtendedLifetime(presence) {}
    }

    @Test func theMenuBarGlyphIsTheAppIconsMarkAsATemplate() throws {
        let glyph = try #require(MenuBarPresence.restingGlyph(), "the bundled origami mark did not load at 1.5 units")
        #expect(glyph.isTemplate)
        #expect(glyph.cgImage(forProposedRect: nil, context: nil, hints: nil) != nil)
    }

    @Test func theMenuBarGlyphMarksAWaitingAgent_andRestsOnceNoneWaits() throws {
        let presence = MenuBarPresence {}
        let resting = try #require(presence.glyph())

        presence.agentsChanged(anyWaiting: true)
        let waiting = try #require(presence.glyph())
        presence.agentsChanged(anyWaiting: false)

        #expect(waiting.isTemplate)
        #expect(waiting.accessibilityDescription == "ZenTerm, an agent is waiting")
        #expect(waiting.cgImage(forProposedRect: nil, context: nil, hints: nil) != nil)
        #expect(resting.accessibilityDescription == "ZenTerm")
        #expect(presence.glyph()?.accessibilityDescription == "ZenTerm")
    }

    private func respond(
        _ cmd: ControlCommand, _ args: ControlArgs = ControlArgs(),
        runAction: @escaping (KeyInterceptor.ReservedChord) -> Void = { _ in }
    ) -> ControlReply? {
        var responder = ControlResponder(windows: { [] }, keyWindow: { nil })
        responder.runAction = runAction
        var reply: ControlReply?
        responder.respond(to: ControlRequest(id: 1, cmd: cmd, args: args)) { reply = $0 }
        return reply
    }
}
