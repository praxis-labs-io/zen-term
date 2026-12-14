import AppKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class QuitKeyTests: XCTestCase {
    private var savedDelegate: (any NSApplicationDelegate)?
    private var savedMenu: NSMenu?

    override func setUp() {
        super.setUp()
        savedDelegate = NSApplication.shared.delegate
        savedMenu = NSApplication.shared.mainMenu
    }

    override func tearDown() {
        NSApplication.shared.delegate = savedDelegate
        NSApplication.shared.mainMenu = savedMenu
        resetCurrentEvent()
        super.tearDown()
    }

    func test_cmdQ_recordsWhetherAPersonPressedIt() throws {
        let delegate = AppDelegate()
        NSApplication.shared.delegate = delegate
        MainMenu.install()
        var askers: [QuitOrigin?] = []
        delegate.terminateForTesting = { _ in askers.append(delegate.quitAskerForTesting) }

        for pid in [QuitOrigin.hardwareSourcePID, Int64(getpid())] {
            let key = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: 12, keyDown: true))
            key.flags = .maskCommand
            key.setIntegerValueField(.eventSourceUnixProcessID, value: pid)
            NSApplication.shared.postEvent(try XCTUnwrap(NSEvent(cgEvent: key)), atStart: true)
            let taken = try XCTUnwrap(
                NSApplication.shared.nextEvent(matching: .keyDown, until: .distantPast, inMode: .default, dequeue: true)
            )
            NSApplication.shared.sendEvent(taken)
        }

        XCTAssertEqual(askers, [.person, .code], "a hardware Cmd-Q, then one this process posted")
    }

    func test_clickingQuitInEitherMenu_recordsWhetherAPersonClicked() throws {
        let delegate = AppDelegate()
        NSApplication.shared.delegate = delegate
        MainMenu.install()
        let presence = MenuBarPresence(showsWithWindows: true, load: { nil }, choose: { _ in })
        var askers: [QuitOrigin?] = []
        delegate.terminateForTesting = { _ in askers.append(delegate.quitAskerForTesting) }
        let appMenu = try XCTUnwrap(NSApplication.shared.mainMenu?.items.first?.submenu)
        let menus = [appMenu, presence.menu.menu]

        for pid in [QuitOrigin.hardwareSourcePID, Int64(getpid())] {
            for menu in menus {
                try makeCurrent(click(postedBy: pid))
                menu.performActionForItem(at: try XCTUnwrap(menu.items.firstIndex { $0.title == "Quit ZenTerm" }))
            }
        }

        XCTAssertEqual(askers, [.person, .person, .code, .code], "hardware clicks, then clicks this process posted")
        withExtendedLifetime(presence) {}
    }

    private func click(postedBy pid: Int64) throws -> NSEvent {
        let click = try XCTUnwrap(
            CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: .zero, mouseButton: .left))
        click.setIntegerValueField(.eventSourceUnixProcessID, value: pid)
        return try XCTUnwrap(NSEvent(cgEvent: click))
    }

    private func makeCurrent(_ event: NSEvent) throws {
        NSApplication.shared.postEvent(event, atStart: true)
        let taken = NSApplication.shared.nextEvent(matching: .any, until: .distantPast, inMode: .default, dequeue: true)
        XCTAssertEqual(taken?.type, event.type)
    }
}
