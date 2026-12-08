import Testing
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class LayoutLoadBudgetTests {
    private let budget = LayoutLoadBudget()
    private let clock = ManualClock()
    private var expired: [String] = []

    init() {
        budget.clock = clock
    }

    private func start(_ restore: String) {
        budget.start(2) { [unowned self] in expired.append(restore) }
    }

    @Test func aLoadThatAnswersInTime_isInTime_andNeverExpires() {
        start("first")
        clock.advance(by: 1)

        #expect(budget.answer())
        clock.advance(by: 5)
        #expect(expired.isEmpty)
    }

    @Test func aLoadPastTheBudget_expiresOnce_andAnswersLate() {
        start("first")
        clock.advance(by: 2)

        #expect(expired == ["first"])
        #expect(!budget.answer())
    }

    @Test func aRestoreStartedWithinAnEarlierOnesBudget_isNotCutShortByTheEarlierTimer() {
        start("first")
        _ = budget.answer()
        clock.advance(by: 1)
        start("second")

        clock.advance(by: 1)
        #expect(expired.isEmpty, "the first restore's timer fired into the second")
        #expect(budget.isAwaiting)
        clock.advance(by: 1)
        #expect(expired == ["second"])
    }

    @Test func aRestoreStartedWhileAnEarlierOneAwaits_takesOverItsTimer() {
        start("first")
        clock.advance(by: 1)
        start("second")

        clock.advance(by: 1)
        #expect(expired.isEmpty, "the first restore's timer fired into the second")
        clock.advance(by: 1)
        #expect(expired == ["second"])
    }
}
