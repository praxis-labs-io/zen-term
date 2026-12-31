import CoreGraphics
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct GlassCardTests {
    private func card(_ x: CGFloat, angle: Double = 0) -> GlassCard {
        GlassCard(
            center: CGPoint(x: x, y: 0), size: CGSize(width: 100, height: 20), angle: angle,
            light: GlassCard.Light(distance: 0, glow: 1))
    }

    @Test func onlyACardInFrontAndInReachCovers() {
        #expect(GlassCard.covers([card(0), card(90), card(300)], reach: 0) == [[], [0], []])
        #expect(GlassCard.covers([card(0), card(150)], reach: 60) == [[], [0]])
    }

    @Test func aTurnedCardCoversWhereItsCornersReach() {
        #expect(GlassCard.covers([card(0, angle: .pi / 2), card(90)], reach: 0) == [[], []])
        #expect(GlassCard.covers([card(0, angle: .pi / 2), card(55)], reach: 0) == [[], [0]])
    }
}
