import AppKit
import XCTest

@testable import ZenTerm

final class SpinnerTests: WindowTestCase {
    private var windows: [NSWindow] = []
    private var spinners: [Spinner] = []

    override func tearDown() {
        for spinner in spinners { spinner.isSpinning = false }
        super.tearDown()
    }

    private func mountedSpinner() -> Spinner {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 40, height: 40), styleMask: [.borderless], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        let spinner = Spinner()
        window.contentView?.addSubview(spinner)
        spinner.frame = NSRect(x: 0, y: 0, width: 13, height: 13)
        spinner.layoutSubtreeIfNeeded()
        windows.append(window)
        spinners.append(spinner)
        return spinner
    }

    func test_aSpinner_isOnTheClockOnlyWhileItSpinsInAWindow() {
        Motion.isReduceMotionEnabled = { false }
        let loose = Spinner()
        loose.isSpinning = true
        XCTAssertFalse(loose.isOnClockForTesting)

        let mounted = mountedSpinner()
        mounted.isSpinning = true
        XCTAssertTrue(mounted.isOnClockForTesting)
        mounted.isSpinning = false
        XCTAssertFalse(mounted.isOnClockForTesting)
    }

    func test_underReduceMotion_aSpinningSpinnerStaysOffTheClock() {
        Motion.isReduceMotionEnabled = { true }
        let spinner = mountedSpinner()
        spinner.isSpinning = true

        XCTAssertFalse(spinner.isOnClockForTesting)
    }
}
