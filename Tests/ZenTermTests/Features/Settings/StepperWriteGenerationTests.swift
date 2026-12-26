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
        writes.type(12, for: "font-size")
        _ = writes.begin("font-size")
        let delayed = writes.takeDraft(for: "font-size")
        #expect(delayed == nil)
    }

    @Test func invalidPrefixCancelsPendingDraft() {
        var writes = StepperWriteGeneration()
        writes.type(9, for: "toast-duration")
        writes.invalidate("toast-duration")
        let delayed = writes.takeDraft(for: "toast-duration")
        #expect(delayed == nil)
    }

    @Test func steppingAnotherRowPreservesTheDraftUntilFlush() {
        var writes = StepperWriteGeneration()
        writes.type(12, for: "font-size")
        _ = writes.begin("cursor-thickness")
        let first = writes.takeDraft(for: "font-size")
        let second = writes.takeDraft(for: "font-size")
        #expect(first == 12)
        #expect(second == nil)
    }

    @Test func aDisabledFocusedActionKeepsItsNearestAvailableAnchor() {
        let stops = [true, false, true, true]

        #expect(SettingsFormSection.focusAnchorIndex(available: stops, current: 1, delta: 1) == 0)
        #expect(SettingsFormSection.focusAnchorIndex(available: stops, current: 1, delta: -1) == 1)
    }

    @Test func anUnavailableCurrentStopDoesNotInventAnAnchor() {
        #expect(SettingsFormSection.focusAnchorIndex(available: [true], current: 2, delta: 1) == nil)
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
