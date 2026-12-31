import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct BrandLightTests {
    @Test func theFrameRateDoesNotChangeThePath() {
        var fast = BrandLight(at: 1)
        var slow = BrandLight(at: 1)
        for _ in 0..<60 { fast.follow(6, for: 1.0 / 60) }
        for _ in 0..<24 { slow.follow(6, for: 1.0 / 24) }
        #expect(abs(fast.position - slow.position) < 0.0001)
    }
}
