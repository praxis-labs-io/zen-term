import ServerKit
import Testing
import ZenTermTestSupport

@testable import TerminalKit

@Suite(.leakChecked)
struct TerminalStatusRecordTests {
    private func state(_ word: String, kind: String? = nil) -> TerminalProgramStatus.State? {
        TerminalStatusRecord(ServerProgramStatus(report: .init(state: word, kind: kind), turn: 0)).status?.state
    }

    @Test func theServersWordsMapToTheStatesASurfaceReports() {
        #expect(state("idle") == .idle)
        #expect(state("working") == .working)
        #expect(state("done") == .done)
        #expect(state("blocked", kind: "question") == .blocked(.question))
        #expect(state("blocked", kind: "permission") == .blocked(.permission))
        #expect(state("blocked", kind: "auth") == .blocked(.auth))
        #expect(state("blocked") == .blocked(nil))
        #expect(state("error") == .failed)
        #expect(state("sleeping") == nil)
    }

    @Test func aReportsTextLosesControlCharacters_andTheTurnCarriesOver() {
        let record = TerminalStatusRecord(
            ServerProgramStatus(
                report: .init(state: "blocked", app: "claude-code", title: "  \u{1B}[2Jfix  ", message: ""), turn: 4))

        #expect(record.status?.title == "[2Jfix")
        #expect(record.status?.message == nil)
        #expect(record.status?.app == "claude-code")
        #expect(record.turn == 4)
    }
}
