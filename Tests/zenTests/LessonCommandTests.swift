import AgentSetup
import Testing
import ZenTermTestSupport

@testable import zen

@Suite(.leakChecked)
struct LessonCommandTests {
    @Test(arguments: [
        ("claude", ["/zen-start --pane t90"]), ("pi", ["/zen-start --pane t90"]),
        ("agy", ["-i", "/zen-start --pane t90"]),
    ])
    func handsTheAgentThisPanesAddressAsOneArgument(agent: String, arguments: [String]) throws {
        let command = try #require(try Zen.parseAsRoot(["lesson", agent]) as? LessonCommand)
        #expect(try command.agentArguments(environment: ["HC_TERMINAL_ID": "t90"]) == arguments)
        #expect(try AgyCommand.parse(arguments).arguments == arguments)
    }

    @Test(arguments: [
        nil, "", "t", "90", "T90", "air/t90", "t90 ", "t90; rm", "t\u{0663}", "$HC_TERMINAL_ID",
    ])
    func refusesAnythingButATerminalOnThisServer(address: String?) throws {
        let command = try #require(try Zen.parseAsRoot(["lesson", "claude"]) as? LessonCommand)
        #expect(throws: ZenFailure.app("Run zen lesson inside a ZenTerm pane.")) {
            try command.agentArguments(environment: address.map { ["HC_TERMINAL_ID": $0] } ?? [:])
        }
    }

    @Test func takesOnlyAnAgentZenTermConnectsAndStaysOutOfHelp() {
        #expect(throws: (any Error).self) { try Zen.parseAsRoot(["lesson", "codex"]) }
        #expect(!Zen.helpMessage().contains("lesson"))
    }
}
