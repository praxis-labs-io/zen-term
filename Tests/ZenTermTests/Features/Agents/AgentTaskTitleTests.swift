import Foundation
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked) struct AgentTaskTitleTests {
    private let folder = URL(fileURLWithPath: PathDisplay.homePath).appendingPathComponent("dev/zen-term")

    private func task(_ title: String, _ names: String...) -> String? {
        AgentTaskTitle.task(in: title, names: names, directory: folder)
    }

    @Test(arguments: [
        "⠸ - Thinking - Ask table vs prose - grok",
        "⠧ - Reading docs/CONTRIBUTING.md - Ask table vs prose - grok",
        "⠙ - Waiting for answers: How should I compare the sidebar, the pa… - Ask table vs prose - grok",
        "⚠ Action required - ⠸ - List panes and read run guide… - Ask table vs prose - grok",
        "Ask table vs prose - grok",
    ])
    func grokKeepsOneTaskInEveryState(title: String) {
        #expect(task(title, "grok") == "Ask table vs prose")
    }

    @Test func grokLaunchedAsCursorAgentLosesTheNameItReports() {
        #expect(task("Ask table vs prose - grok", "cursor-agent", "grok") == "Ask table vs prose")
    }

    @Test(arguments: [
        "Fix login - foo-agent", "Foo Agent | Fix login", "foo-agent: Fix login", "✳ Fix login",
        "⠂ Fix login · Foo Agent",
        "Action required - Fix login - foo-agent", "Fix login - zen-term",
    ])
    func anUnknownAgentsTaskIsFoundByTheSameRule(title: String) {
        #expect(task(title, "foo-agent") == "Fix login")
    }

    @Test func aTasksOwnSeparatorsAndNameStay() {
        #expect(task("Fix A - B - foo", "foo") == "Fix A - B")
        #expect(task("⠸ - Thinking - Fix A - B - foo", "foo") == "Fix A - B")
        #expect(task("Foo migration plan", "foo") == "Foo migration plan")
    }

    @Test(arguments: [
        "", "foo", "Foo", "⠸ foo", "⠸ - Thinking - foo", "zen-term", "foo - zen-term", "~/dev/zen-term",
        "⚠ Action required - foo",
        "✳",
    ])
    func aTitleThatNamesNoTaskIsNone(title: String) {
        #expect(task(title, "foo") == nil)
    }

    @Test func piKeepsItsName_untilItsSessionHasOne() {
        #expect(task("π - zen-term", "pi") == nil)
        #expect(task("π - Fix login - zen-term", "pi") == "Fix login")
    }
}
