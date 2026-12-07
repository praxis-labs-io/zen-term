import AppKit
import Testing

@testable import ZenTerm

@MainActor
final class RetiredSessionPersistenceNoticeTests {
    private let suite = "RetiredSessionPersistenceNoticeTests-\(UUID().uuidString)"
    private let defaults: UserDefaults
    private let notice: RetiredSessionPersistenceNotice

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
        notice = RetiredSessionPersistenceNotice(defaults: defaults)
    }

    deinit {
        defaults.removePersistentDomain(forName: suite)
    }

    @Test func aConfigThatTurnsItOffGetsTheNotice() {
        let toast = notice.pending(configText: "font-size = 14\nsession-persistence = false   # old\n")

        #expect(toast == RetiredSessionPersistenceNotice.toast)
        #expect(toast?.message?.contains("ZenTerm Server") == true)
    }

    @Test func eachMessageLineFitsTheToastWithoutWrapping() throws {
        let message = try #require(RetiredSessionPersistenceNotice.toast.message)
        for line in message.split(separator: "\n") {
            let width = (String(line) as NSString).size(withAttributes: [.font: ToastView.messageFont]).width
            #expect(width <= ToastView.messageMaxWidth, "wraps at \(Int(width))pt: \(line)")
        }
    }

    @Test func theNoticeShowsOnce() {
        notice.shown()

        #expect(notice.pending(configText: "session-persistence = false\n") == nil)
        #expect(
            RetiredSessionPersistenceNotice(defaults: defaults).pending(configText: "session-persistence = false\n")
                == nil)
    }

    @Test func aConfigThatLeavesItOnOrCommentedOutGetsNone() {
        #expect(notice.pending(configText: "session-persistence = true\n") == nil)
        #expect(notice.pending(configText: "# session-persistence = false\n") == nil)
        #expect(notice.pending(configText: "") == nil)
    }
}
