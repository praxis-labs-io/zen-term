import AgentSetup
import Testing
import ZenTermTestSupport

@testable import zen

@Suite(.leakChecked)
struct GuideCommandTests {
    private func guide(_ arguments: String...) throws -> GuideCommand {
        try #require(try Zen.parseAsRoot(["guide"] + arguments) as? GuideCommand)
    }

    @Test func printsTheNamedGuide() throws {
        #expect(try guide("pages").output { "text of \($0.rawValue)" } == "text of pages")
    }

    @Test func listsEveryTopicWithoutOne() throws {
        let text = try guide().output { _ in nil }
        for topic in ZenGuide.allCases { #expect(text.contains("  \(topic.rawValue) ")) }
    }

    @Test func anUnknownTopicIsAUsageErrorThatNamesTheTopics() {
        let error = #expect(throws: (any Error).self) { try Zen.parseAsRoot(["guide", "nope"]) }
        let message = error.map { Zen.fullMessage(for: $0, columns: 80) } ?? ""
        for topic in ZenGuide.allCases { #expect(message.contains(topic.rawValue)) }
    }

    @Test func aMissingBundleFailsInsteadOfPrintingNothing() throws {
        let command = try guide("run")
        #expect(throws: ZenFailure.self) { try command.output { _ in nil } }
    }

    @Test func exactPathRequiresAURLPath() {
        #expect(throws: Never.self) { try Zen.parseAsRoot(["wait", "42", "--url", "/callback", "--exact-path"]) }
        #expect(throws: (any Error).self) { try Zen.parseAsRoot(["wait", "42", "--exact-path"]) }
        #expect(throws: (any Error).self) { try Zen.parseAsRoot(["wait", "42", "--url", "query", "--exact-path"]) }
    }

    @Test func targetOnlyNeedsOnePaneToWaitOn() throws {
        #expect(throws: Never.self) { try Zen.parseAsRoot(["wait", "t7", "--target-only"]) }
        #expect(throws: Never.self) { try Zen.parseAsRoot(["pane", "run", "--wait", "--target-only", "--", "ls"]) }
        #expect(throws: (any Error).self) { try Zen.parseAsRoot(["wait", "--children", "any", "--target-only"]) }
        #expect(throws: (any Error).self) { try Zen.parseAsRoot(["pane", "run", "--target-only", "--", "ls"]) }
    }
}
