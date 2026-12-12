import AppKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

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
                NSApplication.shared.nextEvent(matching: .keyDown, until: nil, inMode: .default, dequeue: true))
            NSApplication.shared.sendEvent(taken)
        }

        XCTAssertEqual(askers, [.person, .code], "a hardware Cmd-Q, then one this process posted")
    }
}
