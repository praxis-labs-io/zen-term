import AppKit
import ControlProtocol
import Testing
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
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

    @Test func viewAnswersWithNoWindowOpen() throws {
        let reply = respond(.view)
        guard case .success(let payload) = reply else {
            Issue.record("view failed: \(reply)")
            return
        }
        #expect(try #require(payload as? ViewResult).windows.isEmpty)
    }

    @Test func theNewWindowActionRunsWithNoWindowOpen() {
        var ran: [KeyAction] = []
        let reply = respond(.action, ControlArgs(name: "new_window")) { ran.append($0) }
        guard case .success = reply else {
            Issue.record("new_window failed: \(reply)")
            return
        }
        #expect(ran == [.command(.newWindow)])
    }

    @Test func anyOtherActionWithNoWindowOpenIsNotFound() {
        var ran: [KeyAction] = []
        let reply = respond(.action, ControlArgs(name: "toggle_sidebar")) { ran.append($0) }
        guard case .failure(let error) = reply else {
            Issue.record("toggle_sidebar ran: \(reply)")
            return
        }
        #expect(error == .noWindow)
        #expect(ran.isEmpty)
    }

    @Test func placingATerminalNoWindowShows_asksThePlacer_thenRefuses() {
        var responder = ControlResponder(windows: { [] }, keyWindow: { nil })
        var asked: [String] = []
        responder.placeTerminal = { address, done in
            asked.append(address)
            done()
        }
        var reply: ControlReply?
        responder.respond(to: ControlRequest(id: 1, cmd: .panePlace, args: ControlArgs(pane: .name("t9")))) {
            reply = $0
        }

        #expect(asked == ["t9"])
        guard case .failure(let error) = reply else {
            Issue.record("pane.place answered a pane no window shows: \(String(describing: reply))")
            return
        }
        #expect(error.code == .refused)
    }

    @Test(
        arguments: [
            (ControlCommand.tabClose, "tab"), (.workspaceClose, "workspace"), (.paneClose, "pane"),
        ], [nil, true])
    func aCloseWithNoTargetOutsideAPane_asksForOne(_ close: (cmd: ControlCommand, kind: String), _ force: Bool?) {
        guard case .failure(let error) = respond(close.cmd, ControlArgs(force: force)) else {
            Issue.record("\(close.cmd.rawValue) closed something with no target")
            return
        }
        #expect(
            error
                == ControlError(
                    .badRequest,
                    "Name the \(close.kind) to close: outside a pane, zen has no \(close.kind) of its own."))
    }

    @Test func placingNeedsATerminalAddress() {
        guard case .failure(let error) = respond(.panePlace, ControlArgs(pane: .token(4))) else {
            Issue.record("pane.place took a token")
            return
        }
        #expect(error.code == .badRequest)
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
        let presence = MenuBarPresence(showsWithWindows: true, load: { nil }, choose: { _ in })
        let appMenuItem = try #require(
            app.mainMenu?.items.first?.submenu?.items.first { $0.title == "Quit and End Programs" })
        let menuBarItem = try #require(presence.menu.menu.items.first { $0.title == "Quit and End Programs" })

        for item in [appMenuItem, menuBarItem] {
            let action = try #require(item.action)
            #expect(app.target(forAction: action, to: item.target, from: item) as AnyObject? === delegate)
        }
        withExtendedLifetime(presence) {}
    }

    @Test func quitInBothMenusReachesTheAppDelegate() throws {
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
        let presence = MenuBarPresence(showsWithWindows: true, load: { nil }, choose: { _ in })
        let appMenuItem = try #require(
            app.mainMenu?.items.first?.submenu?.items.first { $0.title == "Quit ZenTerm" })
        let menuBarItem = try #require(presence.menu.menu.items.first { $0.title == "Quit ZenTerm" })

        for item in [appMenuItem, menuBarItem] {
            let action = try #require(item.action)
            #expect(action == #selector(AppDelegate.quitZenTerm(_:)))
            #expect(app.target(forAction: action, to: item.target, from: item) as AnyObject? === delegate)
        }
        withExtendedLifetime(presence) {}
    }

    @Test func theMenuBarItemShowsWithAWindowOpen_andTheDockIconFollowsWindows() {
        var dock: [Bool] = []
        let presence = MenuBarPresence(
            showsWithWindows: true, load: { nil }, choose: { _ in }, showDock: { dock.append($0) })

        presence.windowsChanged(anyOpen: true)
        let shownWithAWindow = presence.isShown
        presence.windowsChanged(anyOpen: false)
        let shownWithNone = presence.isShown
        presence.windowsChanged(anyOpen: true)
        presence.showsWithWindows = false

        #expect(shownWithAWindow)
        #expect(shownWithNone)
        #expect(!presence.isShown, "turning the setting off with a window open removes the item")
        #expect(dock == [false, true])
    }

    @Test func aMachineChangeAlone_readsTheMenuBarMenuAgain() async {
        let center = NotificationCenter()
        var reads = 0
        let presence = MenuBarPresence(
            showsWithWindows: true,
            load: {
                reads += 1
                return nil
            }, choose: { _ in }, showDock: { _ in }, center: center)
        presence.windowsChanged(anyOpen: true)
        await waitUntil("the first read") { reads == 1 }

        center.post(name: .machinesDidChange, object: nil)

        await waitUntil("a read after the machine change") { reads == 2 }
        presence.showsWithWindows = false
        presence.windowsChanged(anyOpen: true)
    }

    @Test func withTheSettingOffTheMenuBarItemShowsOnlyWithNoWindowOpen() {
        var dock: [Bool] = []
        let presence = MenuBarPresence(
            showsWithWindows: false, load: { nil }, choose: { _ in }, showDock: { dock.append($0) })

        presence.windowsChanged(anyOpen: true)
        let shownWithAWindow = presence.isShown
        presence.windowsChanged(anyOpen: false)
        let shownWithNone = presence.isShown
        presence.windowsChanged(anyOpen: true)

        #expect(!shownWithAWindow)
        #expect(shownWithNone)
        #expect(!presence.isShown)
        #expect(dock == [false, true])
    }

    @Test func theMenuBarGlyphIsTheAppIconsMarkAsATemplate() throws {
        let glyph = try #require(MenuBarPresence.restingGlyph(), "the bundled origami mark did not load at 1.5 units")
        #expect(glyph.isTemplate)
        #expect(glyph.cgImage(forProposedRect: nil, context: nil, hints: nil) != nil)
    }

    @Test func theMenuBarGlyphMarksAWaitingAgent_andRestsOnceNoneWaits() throws {
        let presence = MenuBarPresence(showsWithWindows: true, load: { nil }, choose: { _ in })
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
        runAction: @escaping (KeyAction) -> Void = { _ in }
    ) -> ControlReply? {
        var responder = ControlResponder(windows: { [] }, keyWindow: { nil })
        responder.runAction = runAction
        var reply: ControlReply?
        responder.respond(to: ControlRequest(id: 1, cmd: cmd, args: args)) { reply = $0 }
        return reply
    }
}
