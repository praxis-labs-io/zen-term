import ControlProtocol
import Testing

@testable import ZenTerm

// Which pane.send messages count as a task, and which may set a person's draft aside.
@MainActor
struct ControlPaneSendRuleTests {
    @Test func onlyASubmittedMessageThatIsNoSlashCommandStartsATask() {
        #expect(ControlResponder.startsTask(ControlArgs(text: "review x.swift", enter: true)))
        #expect(ControlResponder.startsTask(ControlArgs(text: "/clear\nand more", enter: true)))
        #expect(!ControlResponder.startsTask(ControlArgs(text: "/clear", enter: true)))
        #expect(!ControlResponder.startsTask(ControlArgs(text: "partial")))
        #expect(!ControlResponder.startsTask(ControlArgs(text: "", enter: true)))
    }

    @Test func onlyATaskSetsADraftAside_andOnlyInAnAgentWithAStash() {
        let task = ControlArgs(text: "review x.swift", enter: true)
        #expect(ControlResponder.setsDraftAside(task, agentHasStash: true))
        #expect(!ControlResponder.setsDraftAside(task, agentHasStash: false))
        #expect(!ControlResponder.setsDraftAside(ControlArgs(text: "/clear", enter: true), agentHasStash: true))
        #expect(!ControlResponder.setsDraftAside(ControlArgs(text: "partial"), agentHasStash: true))
    }
}
