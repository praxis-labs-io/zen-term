import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct AgentRulesTests {
    @Test func onlyClaudeCodeHasADraftStash() {
        #expect(AgentRules.draftStash(for: "claude-code") == Chord(control: true, key: "s"))
        #expect(AgentRules.draftStash(for: "aider") == nil)
        #expect(AgentRules.draftStash(for: nil) == nil)
    }
}
