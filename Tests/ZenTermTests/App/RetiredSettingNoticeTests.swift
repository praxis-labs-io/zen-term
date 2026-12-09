import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
final class RetiredSettingNoticeTests {
    private let suite = "RetiredSettingNoticeTests-\(UUID().uuidString)"
    private let defaults: UserDefaults
    private var shown: [ToastContent] = []
    private var windowTakesIt = true

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
    }

    deinit {
        defaults.removePersistentDomain(forName: suite)
    }

    private func makeNotice(_ setting: RetiredSettingNotice.Setting = .sessionPersistence) -> RetiredSettingNotice {
        RetiredSettingNotice(setting, defaults: defaults) { [unowned self] toast in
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

        #expect(shown == [RetiredSettingNotice.Setting.sessionPersistence.toast])
        #expect(shown.first?.message?.contains("ZenTerm Server") == true)
    }

    @Test func aConfigReadAfterTheWindowsOpenShowsAtOnce() {
        let notice = makeNotice()
        notice.launchWindowsOpened()

        notice.configRead("session-persistence = false\n")

        #expect(shown == [RetiredSettingNotice.Setting.sessionPersistence.toast])
    }

    @Test func aNoticeReadWithNoWindowOpen_showsInTheNextWindow_once() {
        for setting in [RetiredSettingNotice.Setting.sessionPersistence, .remoteHosts] {
            shown = []
            let notice = makeNotice(setting)
            notice.launchWindowsOpened()
            windowTakesIt = false
            notice.configRead("session-persistence = false\nssh-host = devbox\n")
            #expect(shown.isEmpty)

            windowTakesIt = true
            notice.windowOpened()
            notice.windowOpened()

            #expect(shown == [setting.toast], "\(setting.shownKey)")
        }
    }

    @Test func aWindowOpeningBeforeTheLaunchWindowsAreUp_showsNothing() {
        let notice = makeNotice()
        notice.configRead("session-persistence = false\n")

        notice.windowOpened()

        #expect(shown.isEmpty)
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

        #expect(shown == [RetiredSettingNotice.Setting.sessionPersistence.toast])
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

        #expect(shown == [RetiredSettingNotice.Setting.sessionPersistence.toast])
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

    @Test func aConfigWithRemoteHostsGetsTheMachinesNoticeOnce() {
        let notice = makeNotice(.remoteHosts)
        notice.configRead("font-size = 14\nssh-host = devbox: Build box  # old\n")
        notice.launchWindowsOpened()

        let next = makeNotice(.remoteHosts)
        next.configRead("ssh-host = devbox\n")
        next.launchWindowsOpened()

        #expect(shown == [RetiredSettingNotice.Setting.remoteHosts.toast])
    }

    @Test func aConfigWithNoActiveRemoteHostGetsNoMachinesNotice() {
        let notice = makeNotice(.remoteHosts)
        notice.launchWindowsOpened()

        notice.configRead("# ssh-host = devbox\n")
        notice.configRead("ssh-host = -oProxyCommand=x\n")
        notice.configRead("")

        #expect(shown.isEmpty)
    }

    @Test func eachSettingKeepsItsOwnShownMark() {
        let sessionPersistence = makeNotice(.sessionPersistence)
        sessionPersistence.configRead("session-persistence = false\n")
        sessionPersistence.launchWindowsOpened()

        let remoteHosts = makeNotice(.remoteHosts)
        remoteHosts.configRead("ssh-host = devbox\n")
        remoteHosts.launchWindowsOpened()

        #expect(shown.count == 2)
    }

    @Test func eachMessageLineFitsTheToastWithoutWrapping() throws {
        for setting in [RetiredSettingNotice.Setting.sessionPersistence, .remoteHosts] {
            let message = try #require(setting.toast.message)
            for line in message.split(separator: "\n") {
                let width = (String(line) as NSString).size(withAttributes: [.font: ToastView.messageFont]).width
                #expect(width <= ToastView.messageMaxWidth, "wraps at \(Int(width))pt: \(line)")
            }
        }
    }
}
