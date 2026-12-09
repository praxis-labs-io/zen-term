import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
final class ToastDismissalTests {
    private let presenter = ToastPresenter(
        host: NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 600)), topInset: 12, trailingInset: 12,
        clock: ManualClock())

    private var leaving: [String] {
        presenter.pileForTesting.cards.compactMap { $0 as? ToastView }.filter(\.isDismissing).map(\.titleForTesting)
    }

    private func show(_ titles: String...) {
        for title in titles { presenter.show(ToastContent(variant: .info, title: title, message: title)) }
    }

    @Test func dismissOldestTakesTheOldestCard_soRepeatedPressesWalkDownTheStack() {
        show("First", "Second")

        presenter.dismissOldest()
        #expect(leaving == ["First"], "one card down, the oldest")

        presenter.dismissOldest()
        #expect(leaving == ["First", "Second"])
        #expect(!presenter.dismissOldest(), "nothing left to take")
    }

    @Test func bothDismissalsLeaveTheSurfaceFailureCard_whoseExitsAreRetryAndClose() {
        var answered: [String] = []
        let failure = presenter.showSticky(
            WindowController.surfaceFailureToast,
            actions: WindowController.surfaceFailureActions(
                close: { answered.append("close") }, retry: { answered.append("retry") }))
        show("Info")

        presenter.dismissOldest()
        #expect(leaving == ["Info"], "the oldest card that can go goes, past the failure card")

        presenter.dismissAll()
        #expect(!failure.isDismissing, "the card stays")
        #expect(answered.isEmpty, "and neither dismissal answered it")
    }
}
