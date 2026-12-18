import Foundation
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked) struct AgentTaskTitleTests {
    private let folder = URL(fileURLWithPath: PathDisplay.homePath).appendingPathComponent("dev/zen-term")

    private func task(_ title: String, _ names: String..., command: [String] = [], after resting: String? = nil)
        -> String?
    {
        AgentTaskTitle.task(in: title, names: names, directory: folder, command: command, resting: resting)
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

    @Test(arguments: [
        "~/dev/zen-term - foo", "foo - ~/dev/zen-term", "foo: ~/dev/zen-term", "⠸ - Thinking - ~/dev/zen-term - foo",
    ])
    func aPathIsNoTask_whereverTheNameSits(title: String) {
        #expect(task(title, "foo") == nil)
    }

    @Test func aPathBesideATaskIsDropped() {
        #expect(task("foo - Fix login - ~/dev/zen-term", "foo") == "Fix login")
    }

    @Test func aTaskKeepsASingleCharacterSegment() {
        #expect(task("C - Fix compiler warnings - foo", "foo") == "C - Fix compiler warnings")
        #expect(task("A - B - foo", "foo") == "A - B")
    }

    @Test(arguments: ["⠸ - Fix login - foo", "⠸ - Thinking - Fix login - foo", "⠸ - Run a - b - Fix login - foo"])
    func theTaskHoldsStillWhileTheAgentWorks(title: String) {
        #expect(task(title, "foo", after: "Fix login - foo") == "Fix login")
    }

    @Test func aLoneActivityIsNoTask() {
        #expect(task("⠸ - Thinking - foo", "foo", after: "Fix login - foo") == nil)
        #expect(task("⠸ - Thinking - foo", "foo", after: "foo") == nil)
    }

    @Test func anotherMarkInsideTheActivityDoesNotDivideTheTitle() {
        #expect(task("⠸ - Running git log | head - Ask table vs prose - grok", "grok") == "Ask table vs prose")
    }

    @Test func aTitleThatMovedOnDropsTheRestingTask() {
        #expect(task("⠸ - Thinking - Add tests - foo", "foo", after: "Fix login - foo") == "Add tests")
    }

    @Test func aTaskCutWhileWorkingReadsWhole() {
        #expect(
            task(
                "⠹ - Thinking - Probe headers then delete t… - foo", "foo",
                after: "Probe headers then delete them - foo")
                == "Probe headers then delete them")
        #expect(task("⠹ - Thinking - Add t… - foo", "foo", after: "Fix login - foo") == "Add t…")
    }

    @Test(arguments: [
        ("foo --resume", ["/opt/bin/foo", "--resume"]), ("foo --resume", ["node", "/opt/bin/foo", "--resume"]),
        ("python3 foo.py -v", ["/usr/bin/python3", "foo.py", "-v"]), ("cd ~/dev && foo --resume", ["foo", "--resume"]),
        (#"foo "Fix login""#, ["foo", "Fix login"]),
    ])
    func theCommandLineTheShellLeftIsNoTask(title: String, command: [String]) {
        #expect(task(title, "foo", command: command) == nil)
    }

    @Test func aTaskGivenOnTheCommandLineIsStillATask() {
        #expect(task("Fix login - foo", "foo", command: ["foo", "Fix login"]) == "Fix login")
        #expect(task("Fix login", "foo", command: ["foo", "Fix login"]) == "Fix login")
    }

    @Test func aNameOfSeveralWordsIsDroppedBeforeAColon() {
        #expect(task("Foo Agent: Fix login", "foo-agent") == "Fix login")
        #expect(task("Fix login: the second try", "foo-agent") == "Fix login: the second try")
    }

    @Test(arguments: ["foo \"Fix login; add tests\"", "foo 'Fix login; add tests'"])
    func aSeparatorInsideAQuotedArgumentIsPartOfTheCommandLine(title: String) {
        let found = AgentTaskTitle.task(
            in: title, names: ["foo"], directory: folder, command: ["foo", "Fix login; add tests"], resting: nil)
        #expect(found == nil)
    }
}
