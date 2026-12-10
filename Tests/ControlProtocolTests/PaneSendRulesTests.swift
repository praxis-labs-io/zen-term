import ControlProtocol
import Testing
import ZenTermTestSupport

// Which pane.send messages count as a task, and which may set a person's draft aside.
@Suite(.leakChecked)
struct PaneSendRulesTests {
    @Test func onlyASubmittedMessageThatIsNoSlashCommandStartsATask() {
        #expect(PaneSendRules.startsTask(text: "review x.swift", enter: true))
        #expect(PaneSendRules.startsTask(text: "/clear\nand more", enter: true))
        #expect(!PaneSendRules.startsTask(text: "/clear", enter: true))
        #expect(!PaneSendRules.startsTask(text: "partial", enter: false))
        #expect(!PaneSendRules.startsTask(text: "", enter: true))
    }

    @Test func onlyATaskSetsADraftAside_andOnlyInAnAgentWithAStash() {
        #expect(PaneSendRules.setAsideKey(text: "review x.swift", enter: true, agent: "claude") == "ctrl+s")
        #expect(PaneSendRules.setAsideKey(text: "review x.swift", enter: true, agent: "Claude Code") == "ctrl+s")
        #expect(PaneSendRules.setAsideKey(text: "review x.swift", enter: true, agent: "claude-code") == "ctrl+s")
        #expect(PaneSendRules.setAsideKey(text: "review x.swift", enter: true, agent: "aider") == nil)
        #expect(PaneSendRules.setAsideKey(text: "review x.swift", enter: true, agent: nil) == nil)
        #expect(PaneSendRules.setAsideKey(text: "/clear", enter: true, agent: "claude") == nil)
        #expect(PaneSendRules.setAsideKey(text: "partial", enter: false, agent: "claude") == nil)
    }
}
