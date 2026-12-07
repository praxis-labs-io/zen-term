import AppKit
import XCTest
import ZenTermTestSupport

// XCTest, not Swift Testing: dequeuing an event spins the main run loop, which runs Swift Testing's own main-actor jobs inside the test and ends the run.
@MainActor
final class ResetCurrentEventTests: XCTestCase {
    func test_aDequeuedCommandKey_noLongerReadsAsTheCurrentEvent() throws {
        _ = NSApplication.shared
        NSApp.postEvent(try TypedKey.chord("k", .command, keyCode: 40).event(), atStart: true)
        _ = NSApp.nextEvent(matching: .keyDown, until: nil, inMode: .default, dequeue: true)
        XCTAssertEqual(NSApp.currentEvent?.modifierFlags.contains(.command), true)

        resetCurrentEvent()

        XCTAssertNotEqual(NSApp.currentEvent?.modifierFlags.contains(.command), true)
        XCTAssertNotEqual(NSApp.currentEvent?.type, .keyDown)
    }
}
