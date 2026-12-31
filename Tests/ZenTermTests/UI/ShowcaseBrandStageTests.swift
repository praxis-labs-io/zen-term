import Testing
import ZenTermTestSupport

@testable import ZenTerm
@testable import ZenTermAppTestSupport

@Suite(.leakChecked, .scopedAppConfig, ReducedMotion(enabled: false))
struct ShowcaseBrandStageTests {
    private let lifetime = ShowcaseLifetime(clock: ManualClock())

    @Test func cardsThatReduceMotionStilledDoNotLand() {
        let stage = ShowcaseBrandStage(title: "", subtitle: "", lifetime: lifetime)
        Motion.isReduceMotionEnabled = { true }
        stage.reapplyTheme()
        Motion.isReduceMotionEnabled = { false }
        #expect(!stage.leave())
        #expect(!lifetime.isCancelled)
    }

    @Test func movingCardsLand() {
        let stage = ShowcaseBrandStage(title: "", subtitle: "", lifetime: lifetime)
        #expect(stage.leave())
        #expect(!lifetime.isCancelled)
    }
}
