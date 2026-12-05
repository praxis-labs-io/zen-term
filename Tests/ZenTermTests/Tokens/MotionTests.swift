import AppKit
import XCTest

@testable import ZenTerm

final class MotionTests: XCTestCase {
    private let originalReduceMotion = Motion.isReduceMotionEnabled

    override func tearDown() {
        Motion.isReduceMotionEnabled = originalReduceMotion
        super.tearDown()
    }

    func test_reduceMotion_springScaleFadeAppearing_runsItsCompletionSynchronously() {
        Motion.isReduceMotionEnabled = { true }
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))

        var ran = false
        Motion.springScaleFade(view, appearing: true) { ran = true }

        XCTAssertTrue(ran, "completion must run synchronously under Reduce Motion")
    }

    func test_reduceMotion_springScaleFadeDisappearing_runsItsCompletionSynchronously() {
        Motion.isReduceMotionEnabled = { true }
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))

        var ran = false
        Motion.springScaleFade(view, appearing: false) { ran = true }

        XCTAssertTrue(ran)
    }

    func test_reduceMotion_ease_setsModelValueAndRunsCompletion() {
        Motion.isReduceMotionEnabled = { true }
        let layer = CALayer()
        layer.opacity = 0

        var ran = false
        Motion.ease(layer, keyPath: "opacity", to: Float(1)) { ran = true }

        XCTAssertTrue(ran)
        XCTAssertEqual(layer.opacity, 1)
    }

    func test_motionConfig_forcesOnAndOff() {
        MotionConfig.apply(.on)
        XCTAssertTrue(Motion.isReduceMotionEnabled())
        MotionConfig.apply(.off)
        XCTAssertFalse(Motion.isReduceMotionEnabled())
    }

    func test_motionConfig_systemRestoresTheSystemReader() {
        let systemValue = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        MotionConfig.apply(.on)
        XCTAssertTrue(Motion.isReduceMotionEnabled())
        MotionConfig.apply(.system)
        XCTAssertEqual(Motion.isReduceMotionEnabled(), systemValue, "`.system` must restore the OS reader")
    }
}
