import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm
@testable import ZenTermAppTestSupport

@Suite(.leakChecked, .reducedMotion)
@MainActor
final class ToastStackTests {
    private let presenter = ToastPresenter(
        host: NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 500)), topInset: 12, trailingInset: 12,
        dismissAfter: 60, clock: ManualClock())

    private func show(_ title: String) throws -> ToastView {
        presenter.show(ToastContent(variant: .info, title: title, message: "Something happened."))
        return try #require(presenter.pileForTesting.cards.last as? ToastView)
    }

    @Test func anUpdatedCard_comesBackInFrontOfNewerToasts() throws {
        let readout = FontSizeCard(text: "13 pt")
        presenter.present(card: readout)
        _ = try show("Config reloaded")
        let pile = presenter.pileForTesting
        #expect(!pile.isShowing(readout), "precondition: folded behind the newer toast")

        presenter.bringForward(card: readout)

        #expect(pile.front === readout)
    }

    @Test func clear_showsOnlyWhenSomethingHandlesIt() {
        #expect(ToastPile().clearForTesting.isHidden, "a pile nobody clears shows no Clear")
        #expect(!presenter.pileForTesting.clearForTesting.isHidden)
    }

    @Test func dismissingDownToOneToastUnderReduceMotion_foldsTheStack() throws {
        _ = try show("First")
        let second = try show("Second")
        let pile = presenter.pileForTesting
        pile.unfold()
        #expect(pile.isUnfolded, "precondition")

        presenter.dismiss(second)

        #expect(second.superview == nil, "precondition: gone at once without motion")
        #expect(!pile.isUnfolded, "one toast left is not a stack")
    }

    @Test func dismissingDownToOneToast_foldsTheStackAsItLeaves() throws {
        let landings = MotionLandings()
        let originalLanding = Motion.landing
        Motion.landing = landings.hold
        defer {
            landings.discard()
            Motion.landing = originalLanding
        }
        Motion.isReduceMotionEnabled = { false }
        _ = try show("First")
        let second = try show("Second")
        let pile = presenter.pileForTesting
        pile.unfold()
        #expect(pile.isUnfolded, "precondition")

        presenter.dismiss(second)

        #expect(second.superview != nil, "precondition: still on its way out")
        #expect(!pile.isUnfolded, "one toast left is not a stack")
    }
}
