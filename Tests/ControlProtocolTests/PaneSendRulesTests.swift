import ControlProtocol
import Testing
import ZenTermTestSupport

@testable import ZenTerm

// Which pane.send messages count as a task, and which may set a person's draft aside.
@Suite(.leakChecked)
@MainActor
struct PaneSendRulesTests {
    @Test func onlyASubmittedMessageThatIsNoSlashCommandStartsATask() {
        #expect(PaneSendRules.startsTask(ControlArgs(text: "review x.swift", enter: true)))
        #expect(PaneSendRules.startsTask(ControlArgs(text: "/clear\nand more", enter: true)))
        #expect(!PaneSendRules.startsTask(ControlArgs(text: "/clear", enter: true)))
        #expect(!PaneSendRules.startsTask(ControlArgs(text: "partial")))
        #expect(!PaneSendRules.startsTask(ControlArgs(text: "", enter: true)))
    }

    @Test func onlyATaskSetsADraftAside_andOnlyInAnAgentWithAStash() {
        let task = ControlArgs(text: "review x.swift", enter: true)
        #expect(PaneSendRules.setsDraftAside(task, agentHasStash: true))
        #expect(!PaneSendRules.setsDraftAside(task, agentHasStash: false))
        #expect(!PaneSendRules.setsDraftAside(ControlArgs(text: "/clear", enter: true), agentHasStash: true))
        #expect(!PaneSendRules.setsDraftAside(ControlArgs(text: "partial"), agentHasStash: true))
    }
}
