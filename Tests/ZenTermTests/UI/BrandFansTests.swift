import CoreGraphics
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct BrandFansTests {
    @Test(arguments: [
        [CGRect(x: 24, y: 171, width: 305, height: 428), CGRect(x: 338, y: 171, width: 678, height: 394)],
        [CGRect(x: 700, y: 20, width: 90, height: 700), CGRect(x: 5, y: 600, width: 200, height: 60)],
    ])
    func theTopCardsLandWhereverThePanelsAre(panels: [CGRect]) {
        let size = CGSize(width: 1040, height: 768)
        let rest = Motion.Brand(age: 0, reduced: true)
        let cards = BrandFans(size: size, iconY: 290).cards(
            rest, lit: 4, leave: Motion.Brand(age: 3, reduced: false), panels: panels)
        for (card, panel) in zip(cards, panels) {
            #expect(abs(card.center.x + size.width / 2 - panel.midX) < 0.01)
            #expect(abs(card.center.y + size.height / 2 - panel.midY) < 0.01)
            #expect(abs(card.size.width - panel.width) < 0.01 && abs(card.size.height - panel.height) < 0.01)
            #expect(abs(card.angle) < 0.01)
        }
    }
}
