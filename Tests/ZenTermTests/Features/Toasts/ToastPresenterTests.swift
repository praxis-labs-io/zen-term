import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm
@testable import ZenTermAppTestSupport

private func descendants(of view: NSView) -> [NSView] {
    view.subviews.flatMap { [$0] + descendants(of: $0) }
}

@Suite(.leakChecked, .reducedMotion)
@MainActor
final class ToastPresenterTests {
    private let host = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
    private let clock = ManualClock()

    private func content() -> ToastContent {
        ToastContent(variant: .destructive, title: "Close pane?", message: "It's still running.")
    }

    private func actions() -> [ToastAction] {
        [
            ToastAction(title: "Cancel", kind: .cancel) {},
            ToastAction(title: "Close", kind: .destructive) {},
        ]
    }

    private func arrangedToasts() -> [ToastView] {
        descendants(of: host).compactMap { $0 as? ToastView }
    }

    @Test func stickyToast_claimsNeitherReturnNorEsc() throws {
        let presenter = ToastPresenter(host: host, topInset: 12, trailingInset: 12)
        let toast = presenter.showSticky(content(), actions: actions())

        #expect(
            !toast.performKeyEquivalent(with: try TypedKey.returnKey.event()),
            "a non-modal sticky toast must not take Return from the terminal")
        #expect(!toast.performKeyEquivalent(with: try TypedKey.escape.event()), "nor Esc, which vim wants")
        #expect(!toast.performKeyEquivalent(with: try TypedKey.backspace.event()), "nor Delete")
        #expect(!toast.performKeyEquivalent(with: try TypedKey.space.event()), "nor Space")
        #expect(!toast.acceptsFirstResponder, "and it never takes focus from the terminal")
    }

    @Test func show_mountsToastThenAutoDismisses() async {
        let presenter = ToastPresenter(host: host, topInset: 12, trailingInset: 12, dismissAfter: 5, clock: clock)
        presenter.show(content())
        #expect(arrangedToasts().count == 1, "the toast mounts immediately")

        clock.advance(by: 5)
        await waitUntil("the toast to auto-dismiss and be removed") { self.arrangedToasts().isEmpty }
    }

    @Test func aToastRaisedWhereNobodyIsLooking_waitsRatherThanExpiring() async {
        var isPresent = false
        let presenter = ToastPresenter(
            host: host, topInset: 12, trailingInset: 12, dismissAfter: 5,
            isPresent: { isPresent }, clock: clock)

        presenter.show(content())
        #expect(arrangedToasts().count == 1, "precondition: it was raised at all")

        clock.advance(by: 10)
        #expect(arrangedToasts().count == 1, "well past its duration, and nobody has been there yet")

        isPresent = true
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)

        clock.advance(by: 5)
        await waitUntil("the countdown to start once you arrive") { self.arrangedToasts().isEmpty }
    }

    @Test func leavingPartWayThroughTheCountdown_handsTheToastBack() async {
        var isPresent = true
        let presenter = ToastPresenter(
            host: host, topInset: 12, trailingInset: 12, dismissAfter: 5,
            isPresent: { isPresent }, clock: clock)

        presenter.show(content())
        #expect(arrangedToasts().count == 1, "precondition: it was raised, and counting")

        isPresent = false
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: nil)

        clock.advance(by: 10)
        #expect(arrangedToasts().count == 1, "you walked away, so it stopped counting where it was")

        isPresent = true
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)

        clock.advance(by: 5)
        await waitUntil("the countdown to resume once you are back") { self.arrangedToasts().isEmpty }
    }

    @Test func dismiss_isIdempotent_removesExactlyOnce() async {
        let presenter = ToastPresenter(host: host, topInset: 12, trailingInset: 12)
        let toast = presenter.showSticky(content(), actions: actions())
        #expect(arrangedToasts().count == 1)

        presenter.dismiss(toast)
        presenter.dismiss(toast)

        await waitUntil("exactly one removal, no crash on the second dismiss") { self.arrangedToasts().isEmpty }
    }

    @Test func aDismissibleToast_offersDismiss_whichTakesItDown() async throws {
        let presenter = ToastPresenter(host: host, topInset: 12, trailingInset: 12)
        let toast = presenter.showDismissible(ToastContent(variant: .warning, title: "Missing", message: "Why."))
        let dismiss = try #require(
            descendants(of: toast).compactMap { $0 as? AppButton }.first { $0.title == "Dismiss" })

        dismiss.performClick(nil)

        await waitUntil("the toast to come down") { self.arrangedToasts().isEmpty }
    }

    @Test func aToastWithActions_outlivesTheCountdown() async {
        let presenter = ToastPresenter(host: host, topInset: 12, trailingInset: 12, dismissAfter: 5, clock: clock)
        presenter.showSticky(
            ToastContent(variant: .warning, title: "Terminal Didn't Start", message: "Why."),
            actions: [ToastAction(title: "Retry", kind: .primary) {}])
        presenter.show(ToastContent(variant: .info, title: "Plain", message: nil))

        clock.advance(by: 5)
        await waitUntil("the plain toast to run out its countdown") { self.arrangedToasts().count == 1 }
        clock.advance(by: 10)

        #expect(
            arrangedToasts().map(\.titleForTesting) == ["Terminal Didn't Start"],
            "a toast that offers an action stays until you answer it")
    }

    @Test func eachLinkAction_takesItsOwnClick_andRunsItsAction() {
        let presenter = ToastPresenter(host: host, topInset: 12, trailingInset: 12)
        var ran: [String] = []
        let toast = presenter.showSticky(
            ToastContent(variant: .warning, title: "Terminal Didn't Start", message: "Why."),
            actions: ["Close Pane", "Retry"].map { title in
                ToastAction(title: title, kind: .primary) { ran.append(title) }
            })
        host.layoutSubtreeIfNeeded()

        for link in descendants(of: toast).compactMap({ $0 as? AppButton }) {
            for x in [link.bounds.minX + 1, link.bounds.midX, link.bounds.maxX - 1] {
                let point = host.convert(NSPoint(x: x, y: link.bounds.midY), from: link)
                #expect(host.hitTest(point) === link, "something covers \(link.title) at x \(x)")
            }
            link.performClick(nil)
        }

        #expect(ran == ["Close Pane", "Retry"])
    }
}
