import Testing
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct AttentionCardTests {
    @Test func eachCardFollowsItsOwnSetting() {
        let config = LoadedConfig(reading: "attention-toast = sticky\ncompletion-toast = auto\n").general

        #expect(AttentionCard.waiting.dismissal(in: config) == .sticky)
        #expect(AttentionCard.completed(.positive).dismissal(in: config) == .auto)
    }
}
