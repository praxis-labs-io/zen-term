import CoreGraphics
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct BrandFansTests {
    private let size = CGSize(width: 1040, height: 768)
    private let rest = Motion.Brand(age: 0, reduced: true)
    private var fans: BrandFans { BrandFans(size: size, iconY: 290) }

    @Test func theFansMirrorEachOther() {
        let cards = fans.cards(Motion.Brand(age: 0.7, reduced: false), lit: 4)
        #expect(cards.count == BrandFans.count * 2)
        for index in stride(from: 0, to: cards.count, by: 2) {
            let (left, right) = (cards[index], cards[index + 1])
            #expect(left.isMirrored && !right.isMirrored)
            #expect(abs(left.center.x + right.center.x) < 0.001)
            #expect(left.center.y == right.center.y)
            #expect(left.angle == right.angle)
        }
    }

    @Test func theTopCardOpensAwayFromAFootCardThatStays() {
        let frames = [0.1, 0.3, 0.6, 1.45].map { fans.cards(Motion.Brand(age: $0, reduced: false), lit: 4) }
        let foot = frames.map { $0[(BrandFans.count - 1) * 2].center.y }
        #expect(foot.allSatisfy { abs($0 - foot[0]) < 5 })
        let gaps = zip(frames, foot).map { cards, foot in foot - cards[0].center.y }
        #expect(gaps == gaps.sorted())
        #expect(gaps[0] < gaps[3] / 10)
    }

    @Test func aLargerWindowGetsLargerFans() {
        let small = fans.cards(rest, lit: 4)[0]
        let large = BrandFans(size: CGSize(width: 2080, height: 1536), iconY: 580).cards(rest, lit: 4)[0]
        #expect(abs(large.size.width - small.size.width * 2) < 0.001)
        #expect(abs(large.center.x - small.center.x * 2) < 0.001)
        #expect(abs(large.center.y - small.center.y * 2) < 0.001)
    }

    @Test func thePointerPicksACardBelowTheTopAndAboveTheFoot() {
        let picked = stride(from: CGFloat(-200), through: 1000, by: 50).map { fans.card(at: $0) }
        #expect(picked == picked.sorted())
        #expect(picked.first == 0.5)
        #expect(picked.last == Double(BrandFans.count - 2))
    }

    @Test func theBrightestCardIsTheLitOne() throws {
        let cards = fans.cards(rest, lit: 3)
        let brightest = try #require(cards.indices.max { cards[$0].light.glow < cards[$1].light.glow })
        #expect(brightest / 2 == 3)
    }
}
