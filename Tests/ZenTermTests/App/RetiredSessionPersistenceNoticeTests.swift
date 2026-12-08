import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
final class RetiredSessionPersistenceNoticeTests {
    private let suite = "RetiredSessionPersistenceNoticeTests-\(UUID().uuidString)"
    private let defaults: UserDefaults
    private var shown: [ToastContent] = []
    private var windowTakesIt = true

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
    }

    deinit {
        defaults.removePersistentDomain(forName: suite)
    }

    private func makeNotice() -> RetiredSessionPersistenceNotice {
        RetiredSessionPersistenceNotice(defaults: defaults) { [unowned self] toast in
            guard self.windowTakesIt else { return false }
            self.shown.append(toast)
            return true
        }
    }

    @Test func aConfigThatTurnsItOffGetsTheNoticeOnceTheLaunchWindowsOpen() {
        let notice = makeNotice()
        notice.configRead("font-size = 14\nsession-persistence = false   # old\n")
        #expect(shown.isEmpty)

        notice.launchWindowsOpened()

        #expect(shown == [RetiredSessionPersistenceNotice.toast])
        #expect(shown.first?.message?.contains("ZenTerm Server") == true)
    }

    @Test func aConfigReadAfterTheWindowsOpenShowsAtOnce() {
        let notice = makeNotice()
        notice.launchWindowsOpened()

        notice.configRead("session-persistence = false\n")

        #expect(shown == [RetiredSessionPersistenceNotice.toast])
    }

    @Test func theNoticeShowsOnceAcrossLaunches() {
        let first = makeNotice()
        first.configRead("session-persistence = false\n")
        first.launchWindowsOpened()

        let next = makeNotice()
        next.configRead("session-persistence = false\n")
        next.launchWindowsOpened()

        #expect(shown.count == 1)
    }

    @Test func aLaunchWithNoWindowToTakeItKeepsItForTheNextLaunch() {
        windowTakesIt = false
        let first = makeNotice()
        first.configRead("session-persistence = false\n")
        first.launchWindowsOpened()
        windowTakesIt = true

        let next = makeNotice()
        next.configRead("session-persistence = false\n")
        next.launchWindowsOpened()

        #expect(shown == [RetiredSessionPersistenceNotice.toast])
    }

    @Test func itShowsAgainWhenTheWindowHoldingItCloses() {
        let notice = makeNotice()
        notice.configRead("session-persistence = false\n")
        notice.launchWindowsOpened()

        notice.windowHoldingItClosed()

        #expect(shown.count == 2)
    }

    @Test func reopeningTheWindowsLaterInTheLaunchDoesNotShowItAgain() {
        let notice = makeNotice()
        notice.configRead("session-persistence = false\n")
        notice.launchWindowsOpened()

        notice.launchWindowsOpened()

        #expect(shown.count == 1)
    }

    @Test func anInvalidLaterAssignmentKeepsItOff() {
        let notice = makeNotice()
        notice.launchWindowsOpened()

        notice.configRead("session-persistence = false\nsession-persistence = maybe\n")

        #expect(shown == [RetiredSessionPersistenceNotice.toast])
    }

    @Test func aConfigThatLeavesItOnOrCommentedOutGetsNone() {
        let notice = makeNotice()
        notice.launchWindowsOpened()

        notice.configRead("session-persistence = true\n")
        notice.configRead("# session-persistence = false\n")
        notice.configRead("session-persistence = false\nsession-persistence = true\n")
        notice.configRead("")

        #expect(shown.isEmpty)
    }

    @Test func eachMessageLineFitsTheToastWithoutWrapping() throws {
        let message = try #require(RetiredSessionPersistenceNotice.toast.message)
        for line in message.split(separator: "\n") {
            let width = (String(line) as NSString).size(withAttributes: [.font: ToastView.messageFont]).width
            #expect(width <= ToastView.messageMaxWidth, "wraps at \(Int(width))pt: \(line)")
        }
    }
}
