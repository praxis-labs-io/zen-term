import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm
@testable import ZenTermAppTestSupport

@Suite(.leakChecked, .reducedMotion)
@MainActor
final class ToastCountdownTests {
    private let clock = ManualClock()
    private let host = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 500))
    private lazy var presenter = ToastPresenter(
        host: host, topInset: 12, trailingInset: 12, dismissAfter: 5, clock: clock)

    private var pointerLocation = NSPoint(x: -1, y: -1)

    init() {
        PointerRest.pointerLocation = { [weak self] in self?.pointerLocation ?? .zero }
        _ = PointerRest.claimPointerMove()
    }

    isolated deinit {
        PointerRest.pointerLocation = { NSEvent.mouseLocation }
    }

    private func show(_ title: String) -> ToastView {
        presenter.showSticky(
            ToastContent(variant: .info, title: title, message: nil), actions: [], autoDismiss: true)
    }

    private func pile(of toast: ToastView) throws -> ToastPile {
        try #require(toast.superview as? ToastPile)
    }

    private func pointer(_ type: NSEvent.EventType) throws -> NSEvent {
        try #require(
            NSEvent.enterExitEvent(
                with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                eventNumber: 0, trackingNumber: 0, userData: nil))
    }

    @Test func aCoveredToast_startsItsWholeDurationWhenItComesToTheFront() {
        let first = show("First")
        clock.advance(by: 3)
        let second = show("Second")

        clock.advance(by: 4.9)
        #expect(!first.isDismissing, "covered, so its own 5 seconds do not run out")
        #expect(!second.isDismissing)

        clock.advance(by: 0.1)
        #expect(second.isDismissing, "the front toast runs out")
        #expect(!first.isDismissing)

        clock.advance(by: 4.9)
        #expect(!first.isDismissing, "a whole duration from when it came to the front")
        clock.advance(by: 0.1)
        #expect(first.isDismissing)
    }

    @Test func thePointerOverThePile_pausesTheCountdown_andLeavingRestartsIt() throws {
        let toast = show("First")
        let pile = try pile(of: toast)
        clock.advance(by: 3)
        pile.mouseEntered(with: try pointer(.mouseEntered))

        clock.advance(by: 10)
        #expect(!toast.isDismissing, "paused under the pointer")

        pile.mouseExited(with: try pointer(.mouseExited))
        clock.advance(by: 4.9)
        #expect(!toast.isDismissing, "restarted, not resumed")
        clock.advance(by: 0.1)
        #expect(toast.isDismissing)
    }

    @Test func typingWithThePointerOverThePile_letsTheCountdownRun_untilThePointerMoves() throws {
        let toast = show("First")
        let pile = try pile(of: toast)
        PointerRest.restUntilPointerMoves()
        pile.mouseEntered(with: try pointer(.mouseEntered))

        clock.advance(by: 4)
        pointerLocation.x += 10
        pile.mouseMoved(
            with: try #require(
                NSEvent.mouseEvent(
                    with: .mouseMoved, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                    eventNumber: 0, clickCount: 0, pressure: 0)))
        (toast.superview as? any HoverSuppressing)?.pointerRestDidChange()
        clock.advance(by: 10)
        #expect(!toast.isDismissing, "paused once the pointer moved")

        PointerRest.restUntilPointerMoves()
        (toast.superview as? any HoverSuppressing)?.pointerRestDidChange()
        clock.advance(by: 5)
        #expect(toast.isDismissing, "a pointer that rests while you type is not on the toast")
        pointerLocation.x += 10
        _ = PointerRest.claimPointerMove()
    }

    @Test func aPointerThatLeftWhileTheAppWasInactive_leavesNothingPaused() throws {
        let toast = show("First")
        let pile = try pile(of: toast)
        pile.mouseEntered(with: try pointer(.mouseEntered))

        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        clock.advance(by: 5)

        #expect(toast.isDismissing)
    }

    @Test func unfolding_pausesEveryToast_andFoldingRestartsOnlyTheFront() throws {
        let first = show("First")
        let second = show("Second")
        let pile = try pile(of: second)
        pile.unfold()

        clock.advance(by: 10)
        #expect(!first.isDismissing && !second.isDismissing)

        pile.fold()
        clock.advance(by: 5)
        #expect(second.isDismissing)
        #expect(!first.isDismissing)
    }

    @Test func aStickyToastInFront_holdsTheOneBehindUntilItIsAnswered() {
        let covered = show("Covered")
        let sticky = presenter.showDismissible(ToastContent(variant: .warning, title: "Sticky", message: nil))

        clock.advance(by: 20)
        #expect(!covered.isDismissing)
        #expect(!sticky.isDismissing)

        presenter.dismiss(sticky)
        clock.advance(by: 4.9)
        #expect(!covered.isDismissing)
        clock.advance(by: 0.1)
        #expect(covered.isDismissing)
    }

    @Test func aCardInFront_holdsTheToastBehindUntilItGoes() {
        let covered = show("Covered")
        let card = FontSizeCard(text: "13 pt")
        presenter.present(card: card)
        clock.advance(by: 20)
        #expect(!covered.isDismissing)

        presenter.remove(card: card)
        clock.advance(by: 5)
        #expect(covered.isDismissing)
    }

    @Test func dismissingACoveredToast_leavesTheFrontCountdownRunning() {
        let covered = show("Covered")
        let front = show("Front")
        clock.advance(by: 3)

        presenter.dismiss(covered)
        clock.advance(by: 2)

        #expect(front.isDismissing, "its countdown was not restarted")
    }

    @Test func clearingAll_leavesNoCountdownRunning() {
        let toasts = [show("First"), show("Second")]
        for toast in toasts {
            toast.onClose = { [presenter, weak toast] in toast.map(presenter.dismiss) }
        }

        presenter.dismissAll()

        #expect(toasts.allSatisfy { $0.isDismissing })
        #expect(!clock.hasPendingWork)
    }
}
