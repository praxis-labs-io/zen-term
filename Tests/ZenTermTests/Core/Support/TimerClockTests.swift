import AppKit
import XCTest

@testable import ZenTerm

@MainActor
final class TimerClockTests: XCTestCase {
    func test_aDelayFires_whileAMenuTracksTheMouse() {
        _ = NSApplication.shared
        var fired = false
        _ = TimerClock().schedule(after: 0) { fired = true }

        let deadline = Date().addingTimeInterval(5)
        while !fired, Date() < deadline { RunLoop.current.run(mode: .eventTracking, before: deadline) }

        XCTAssertTrue(fired, "a menu tracks the mouse in the event-tracking mode")
    }
}
