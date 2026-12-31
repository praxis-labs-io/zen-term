import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct BrandLightTests {
    @Test func theLightEasesOntoTheTargetWithoutPassingIt() {
        var light = BrandLight(card: 1)
        var path = [light.card]
        for _ in 0..<240 {
            light.follow(6, for: 1.0 / 60)
            path.append(light.card)
        }
        #expect(path == path.sorted())
        #expect(path.allSatisfy { $0 <= 6 })
        #expect(light.isSettled(on: 6))
    }

    @Test func theFrameRateDoesNotChangeThePath() {
        var fast = BrandLight(card: 1)
        var slow = BrandLight(card: 1)
        for _ in 0..<60 { fast.follow(6, for: 1.0 / 60) }
        for _ in 0..<24 { slow.follow(6, for: 1.0 / 24) }
        #expect(abs(fast.card - slow.card) < 0.0001)
    }
}
