import AppKit
import TerminalKit
import XCTest

@testable import ZenTerm

@MainActor
final class WindowFrameMemoryTests: WindowTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!
    private var memory: WindowFrameMemory!
    private var controller: WindowController?

    override func setUpWithError() throws {
        try super.setUpWithError()
        suiteName = "zenterm-window-frame-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        memory = WindowFrameMemory(defaults: defaults)
        TerminalSurfaceFactory.makeOverride = { RecordingSurface() }
        Motion.isReduceMotionEnabled = { true }
    }

    override func tearDownWithError() throws {
        controller?.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        controller = nil
        TerminalSurfaceFactory.makeOverride = nil
        defaults.removePersistentDomain(forName: suiteName)
        try super.tearDownWithError()
    }

    private func makeShownController() -> WindowController {
        let c = WindowController(contentRect: NSRect(x: 0, y: 0, width: 900, height: 560), initialCWD: nil)
        controller = c
        c.frameMemory = memory
        c.mountAndStart()
        c.window.orderFront(nil)
        return c
    }

    private func onScreenFrame(width: CGFloat, height: CGFloat) throws -> NSRect {
        let visible = try XCTUnwrap(NSScreen.main?.visibleFrame)
        return NSRect(x: visible.minX + 40, y: visible.minY + 30, width: width, height: height)
    }

    func test_movingAShownWindow_remembersItsFrame() throws {
        let c = makeShownController()
        let moved = try onScreenFrame(width: c.window.frame.width, height: c.window.frame.height)

        c.window.setFrameOrigin(moved.origin)

        XCTAssertEqual(memory.frame, c.window.frame)
        XCTAssertEqual(memory.frame?.origin, moved.origin)
    }

    func test_resizingAShownWindow_remembersItsSize() throws {
        let c = makeShownController()
        let resized = try onScreenFrame(width: 700, height: 500)

        c.window.setFrame(resized, display: true)

        XCTAssertEqual(memory.frame?.size, NSSize(width: 700, height: 500))
    }

    func test_fillingTheScreen_remembersTheFrameBeforeIt() throws {
        let c = makeShownController()
        let placed = try onScreenFrame(width: 700, height: 500)
        c.window.setFrame(placed, display: true)

        c.handle(.fillScreen)

        XCTAssertNotEqual(c.window.frame, placed, "fill screen did not change the frame")
        XCTAssertEqual(memory.frame, placed)
    }

    func test_theLaunchWindow_opensAtTheRememberedFrame() throws {
        let remembered = try onScreenFrame(width: 820, height: 610)
        defaults.set(NSStringFromRect(remembered), forKey: WindowFrameMemory.key)
        let delegate = AppDelegate(windowFrames: memory)

        delegate.addWindowForTesting(atLaunch: true)

        let launched = try XCTUnwrap(delegate.windowsForTesting.first)
        XCTAssertEqual(launched.window.frame, remembered)
        launched.windowWillClose(Notification(name: NSWindow.willCloseNotification))
    }

    func test_aWindowNotYetShown_isNotRemembered() {
        let window = HostWindow(contentRect: NSRect(x: 10, y: 10, width: 800, height: 600))

        memory.remember(window, placedFrame: window.frame)

        XCTAssertNil(memory.frame)
    }

    func test_anUnreadableStoredFrame_readsAsNone() {
        defaults.set("not a frame", forKey: WindowFrameMemory.key)
        XCTAssertNil(memory.frame)
        defaults.set(NSStringFromRect(NSRect(x: 5, y: 5, width: 0, height: 300)), forKey: WindowFrameMemory.key)
        XCTAssertNil(memory.frame)
    }

    func test_aRememberedFrameOnScreen_isRestoredExactly() throws {
        let window = HostWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 560))
        let remembered = try onScreenFrame(width: 820, height: 610)

        window.setFrameWithinLimits(remembered, animate: false)

        XCTAssertEqual(window.frame, remembered)
    }
}
