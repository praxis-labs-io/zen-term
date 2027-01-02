import Testing
import ZenTermTestSupport

@testable import TerminalKit

@Suite(.leakChecked)
struct TerminalIdentityVersionTests {
    @Test func theVersion_isOneClaudeReportsProgressTo() throws {
        let version = try #require(TerminalIdentity.environment["TERM_PROGRAM_VERSION"])
        let core = version.split(separator: "-").first.map(String.init) ?? ""
        let parts = core.split(separator: ".").compactMap { Int($0) }

        #expect(TerminalIdentity.environment["TERM_PROGRAM"] == "ghostty")
        #expect(parts.count == 3, "\(version) is not a semantic version")
        #expect(!parts.lexicographicallyPrecedes([1, 2, 0]), "Claude sends progress only from ghostty 1.2.0 on")
    }
}
