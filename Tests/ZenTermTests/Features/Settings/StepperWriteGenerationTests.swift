import Testing

@testable import ZenTerm

@Suite(.leakChecked)
struct StepperWriteGenerationTests {
    @Test func staleCompletionCannotSettleNewerWriteOrRemount() {
        var writes = StepperWriteGeneration()
        let first = writes.begin("font-size")
        let second = writes.begin("font-size")
        let stale = writes.settle("font-size", generation: first)
        #expect(!stale)
        #expect(writes.isPending("font-size"))
        let settled = writes.settle("font-size", generation: second)
        #expect(settled)
        let afterRemount = writes.begin("font-size")
        #expect(afterRemount > second)
    }

    @Test func typedDraftIsSupersededByImmediateStep() {
        var writes = StepperWriteGeneration()
        let typed = writes.begin("font-size")
        let stepped = writes.begin("font-size")
        let stale = writes.settle("font-size", generation: typed)
        #expect(!stale)
        let settled = writes.settle("font-size", generation: stepped)
        #expect(settled)
    }

    @Test func invalidPrefixCancelsPendingDraft() {
        var writes = StepperWriteGeneration()
        _ = writes.begin("font-size")
        writes.cancel("font-size")
        #expect(!writes.isPending("font-size"))
    }

    @Test func latestFailureSettlesOnlyLatestWrite() {
        var writes = StepperWriteGeneration()
        let first = writes.begin("background-alpha")
        let latest = writes.begin("background-alpha")
        let stale = writes.settle("background-alpha", generation: first)
        #expect(!stale)
        let settled = writes.settle("background-alpha", generation: latest)
        #expect(settled)
        #expect(!writes.isPending("background-alpha"))
    }
}
