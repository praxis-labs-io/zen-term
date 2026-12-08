import Foundation
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
final class LastWindowNoticeTests {
    private let suite = "LastWindowNoticeTests-\(UUID().uuidString)"
    private let defaults: UserDefaults
    private let notice: LastWindowNotice

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
        notice = LastWindowNotice(defaults: defaults)
    }

    deinit {
        defaults.removePersistentDomain(forName: suite)
    }

    private func message(_ prompt: ConfirmPrompt?) -> String? {
        guard case .message(let text)? = prompt?.body else { return nil }
        return text
    }

    @Test func theFirstCloseThatKeepsProgramsSaysWhereZenTermWent() {
        let prompt = notice.closePrompt(stopsOutsideServer: false, keepsPrograms: true)

        #expect(prompt?.title == "Close Window")
        #expect(message(prompt)?.contains("menu bar") == true)
    }

    @Test func onceAClosingKeptPrograms_theNoticeNeverShowsAgain() {
        notice.closed(keepingPrograms: true)

        #expect(notice.closePrompt(stopsOutsideServer: false, keepsPrograms: true) == nil)
        #expect(LastWindowNotice(defaults: defaults).closePrompt(stopsOutsideServer: false, keepsPrograms: true) == nil)
    }

    @Test func aCloseThatKeptNothingRunningLeavesTheNoticeForLater() {
        notice.closed(keepingPrograms: false)

        #expect(notice.closePrompt(stopsOutsideServer: false, keepsPrograms: true) != nil)
    }

    @Test func aCloseWithNoProgramsRunningAsksNothing() {
        #expect(notice.closePrompt(stopsOutsideServer: false, keepsPrograms: false) == nil)
    }

    @Test func aCloseThatStopsAnSSHPaneAlwaysAsks_andPointsToTheMenuBarOnlyTheFirstTime() {
        let first = message(notice.closePrompt(stopsOutsideServer: true, keepsPrograms: true))
        notice.closed(keepingPrograms: true)
        let later = message(notice.closePrompt(stopsOutsideServer: true, keepsPrograms: true))

        #expect(first?.contains("SSH host panes") == true)
        #expect(first?.contains("menu bar") == true)
        #expect(later?.contains("SSH host panes") == true)
        #expect(later?.contains("menu bar") == false)
    }
}
