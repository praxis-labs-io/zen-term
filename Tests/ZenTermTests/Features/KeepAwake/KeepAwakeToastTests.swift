import AppKit
import XCTest

@testable import ZenTerm

final class KeepAwakeToastTests: XCTestCase {
    private let ended: [KeepAwake.Release] = [
        .agentsFinished, .timeUp(30 * 60), .timeUp(60 * 60), .timeUp(2 * 60 * 60), .battery(percent: 9),
    ]
    private let refused: [KeepAwake.Refusal] = [
        .nothingWorking, .battery(percent: 8, stop: 10), .system, .display,
    ]

    func test_eachRelease_namesItsCause() {
        let messages = ended.map { KeepAwakeToasts.ended($0).message }
        XCTAssertEqual(
            messages,
            [
                "Agents finished.\nYour Mac can sleep again.",
                "The 30 minutes are up.\nYour Mac can sleep again.",
                "The hour is up.\nYour Mac can sleep again.",
                "The 2 hours are up.\nYour Mac can sleep again.",
                "Battery is at 9%.\nYour Mac can sleep again.",
            ])
        XCTAssertEqual(KeepAwakeToasts.ended(.battery(percent: 9)).variant, .warning)
        XCTAssertEqual(KeepAwakeToasts.ended(.agentsFinished).variant, .info)
    }

    func test_anEndWhilePanesStillHold_saysTheMacStaysAwake() {
        XCTAssertEqual(
            KeepAwakeToasts.ended(.timeUp(60 * 60), panesHolding: 1).message,
            "The hour is up.\nA pane holds your Mac awake.")
        XCTAssertEqual(
            KeepAwakeToasts.ended(.agentsFinished, panesHolding: 3).message,
            "Agents finished.\n3 panes hold your Mac awake.")
        XCTAssertEqual(
            KeepAwakeToasts.ended(.battery(percent: 9), panesHolding: 2).message,
            "Battery is at 9%.\nYour Mac can sleep again.", "the server ends the panes' holds below the stop too")
    }

    func test_aHoldThatNeverStarted_isNotCalledEnded() {
        for refusal in refused where refusal != .display {
            XCTAssertEqual(KeepAwakeToasts.refused(refusal).title, "Keep Awake Didn't Start")
        }
        XCTAssertEqual(
            KeepAwakeToasts.refused(.battery(percent: 8, stop: 10)).message,
            "Battery is at 8%, below the 10% stop.")
        XCTAssertEqual(KeepAwakeToasts.refused(.system).message, "macOS refused to keep your Mac awake.")
    }

    func test_aRefusedDisplay_saysTheMacStaysAwake() {
        XCTAssertEqual(KeepAwakeToasts.refused(.display).title, "Display Can Sleep")
        XCTAssertEqual(
            KeepAwakeToasts.refused(.display).message, "macOS refused to keep it on.\nYour Mac stays awake.")
    }

    func test_copy_fitsTheToastWithoutWrapping() {
        let toasts =
            ended.map { KeepAwakeToasts.ended($0) }
            + ended.map { KeepAwakeToasts.ended($0, panesHolding: 12) }
            + refused.map { KeepAwakeToasts.refused($0) }
        for toast in toasts {
            for line in (toast.message ?? "").split(separator: "\n") {
                let width = (String(line) as NSString).size(withAttributes: [.font: ToastView.messageFont]).width
                XCTAssertLessThanOrEqual(width, ToastView.messageMaxWidth, "wraps: \(line)")
            }
            let titleWidth = (toast.title as NSString).size(withAttributes: [.font: ToastView.titleFont]).width
            XCTAssertLessThanOrEqual(titleWidth, ToastView.titleMaxWidth, "truncates: \(toast.title)")
        }
    }

    func test_paletteCommands_startTheHoldTheirTitlesName() {
        XCTAssertEqual(AppDelegate.keepAwakeStart(for: .command(.keepAwake))?.until, .turnedOff)
        XCTAssertEqual(AppDelegate.keepAwakeStart(for: .command(.keepAwakeUntilAgentsFinish))?.until, .agentsFinish)
        XCTAssertEqual(AppDelegate.keepAwakeStart(for: .command(.keepAwakeForOneHour))?.until, .duration(60 * 60))
        let display = AppDelegate.keepAwakeStart(for: .command(.keepAwakeDisplay))
        XCTAssertNotNil(display)
        XCTAssertNil(display?.until, "keeps the hold's end")
        XCTAssertEqual(display?.display, true)
        XCTAssertNil(AppDelegate.keepAwakeStart(for: .command(.keepAwakeOff)))
    }
}
