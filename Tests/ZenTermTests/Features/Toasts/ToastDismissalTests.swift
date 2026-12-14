import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm
@testable import ZenTermAppTestSupport

@Suite(.leakChecked, .scopedMotion)
@MainActor
final class ToastDismissalTests {
    private let presenter = ToastPresenter(
        host: NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 600)), topInset: 12, trailingInset: 12,
        clock: ManualClock())

    private func show(_ title: String) -> ToastView? {
        presenter.show(ToastContent(variant: .info, title: title, message: title))
        return presenter.pileForTesting.cards.last as? ToastView
    }

    // Under Reduce Motion a dismissed card leaves the pile at once, so the cards are held, not read back from it.
    private func withReduceMotion(_ reduced: Bool, _ body: () throws -> Void) rethrows {
        let saved = Motion.isReduceMotionEnabled
        defer { Motion.isReduceMotionEnabled = saved }
        Motion.isReduceMotionEnabled = { reduced }
        try body()
    }

    @Test(arguments: [false, true])
    func dismissOldestTakesTheOldestCard_soRepeatedPressesWalkDownTheStack(reduceMotion: Bool) throws {
        try withReduceMotion(reduceMotion) {
            let first = try #require(show("First"))
            let second = try #require(show("Second"))

            presenter.dismissOldest()
            #expect(first.isDismissing, "the oldest goes first")
            #expect(!second.isDismissing, "one card down, not both")

            presenter.dismissOldest()
            #expect(second.isDismissing)
            #expect(!presenter.dismissOldest(), "nothing left to take")
        }
    }

    @Test(arguments: [false, true])
    func bothDismissalsLeaveTheSurfaceFailureCard_whoseExitsAreRetryAndClose(reduceMotion: Bool) throws {
        try withReduceMotion(reduceMotion) {
            var answered: [String] = []
            let failure = SurfaceFailureToast.show(
                in: presenter, retry: { answered.append("retry") }, close: { answered.append("close") })
            let info = try #require(show("Info"))

            presenter.dismissOldest()
            #expect(info.isDismissing, "the oldest card that can go goes, past the failure card")

            presenter.dismissAll()
            #expect(!failure.isDismissing, "the card stays")
            #expect(answered.isEmpty, "and neither dismissal answered it")
        }
    }
}
