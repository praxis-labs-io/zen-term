import Foundation
import TerminalKit
import Testing
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct TerminalFactsTests {
    private let composed = "caf\u{e9}"
    private let decomposed = "cafe\u{301}"

    private func facts(title: String, folder: String, agent: AgentFacts? = nil) -> TerminalFacts {
        TerminalFacts(
            title: title, directory: URL(fileURLWithPath: "/tmp/my \(folder)"), foreground: nil, agent: agent)
    }

    @Test func aPathTitleReadsAsItsFolder_howeverEitherSpellsAnAccent() {
        for (title, folder) in [(composed, decomposed), (decomposed, composed)] {
            let pane = FocusedPane.terminal(facts: facts(title: "/tmp/my \(title)", folder: folder))
            #expect(liveTabName(focused: pane, home: "/Users/ada") == "my \(composed)")
        }
    }

    @Test func anAgentsNameIsDroppedFromItsTask_howeverEitherSpellsAnAccent() {
        for (title, name) in [(composed, decomposed), (decomposed, composed)] {
            let agent = AgentFacts(names: [name], restingTitle: nil)
            let pane = facts(title: "Fix login - \(title)", folder: "app", agent: agent)
            #expect(reportedTask(facts: pane, home: "/Users/ada") == "Fix login")
        }
    }
}
