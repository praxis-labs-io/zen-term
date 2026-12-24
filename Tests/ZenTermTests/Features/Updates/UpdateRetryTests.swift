import Foundation
import Sparkle
import Testing
import ZenTermTestSupport
import os

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
final class UpdateRetryTests {
    private final class Checker: UpdateChecker {
        var sessionInProgress = true
        private(set) var checks = 0

        func checkForUpdates() {
            checks += 1
            sessionInProgress = true
        }
    }

    private final class Replies: Sendable {
        private let seen = OSAllocatedUnfairLock<[SPUUserUpdateChoice]>(initialState: [])
        var choices: [SPUUserUpdateChoice] { seen.withLock { $0 } }
        var reply: AppUpdate.Reply { { [seen] choice in seen.withLock { $0.append(choice) } } }
    }

    private let release = AppUpdate.Release(version: "9.9.9", notes: ["Fix"], notesURL: nil, isCritical: false)
    private let failure = NSError(domain: "test", code: 1)
    private let appUpdate = AppUpdate()
    private let driver = ZenUpdateDriver()
    private let checker = Checker()
    private var toasts: [String] = []
    private var isDialogVisible = false

    init() {
        driver.appUpdate = appUpdate
        appUpdate.checker = checker
        driver.announce = { [unowned self] in toasts.append($0.title) }
        driver.isDialogVisible = { [unowned self] in isDialogVisible }
    }

    private func failTheDownload() {
        driver.found(release, stage: .notDownloaded, reply: { _ in })
        appUpdate.install()
        driver.showDownloadInitiated(cancellation: {})
        driver.showUpdaterError(failure, acknowledgement: {})
    }

    private func closeTheSession() {
        driver.dismissUpdateInstallation()
        finishTheSession()
    }

    private func finishTheSession() {
        checker.sessionInProgress = false
        appUpdate.sessionChanged()
    }

    private func retryAfterAFailure() {
        failTheDownload()
        closeTheSession()
        appUpdate.retry()
        driver.showUserInitiatedUpdateCheck(cancellation: {})
        toasts = []
    }

    @Test func aFailedDownload_outlivesItsSession_andIsAnnouncedOnce() {
        var acknowledged = 0
        driver.found(release, stage: .notDownloaded, reply: { _ in })
        appUpdate.install()
        driver.showUpdaterError(failure) { acknowledged += 1 }
        closeTheSession()

        #expect(appUpdate.status == .failed(release))
        #expect(acknowledged == 1)
        #expect(toasts == [ZenUpdateDriver.downloadFailedNotice.title])
        #expect(checker.checks == 0, "nothing retries unasked")
    }

    @Test func aFailureWhilePreparingOrRelaunching_isKeptToo() {
        driver.found(release, stage: .notDownloaded, reply: { _ in })
        appUpdate.install()
        driver.showDownloadDidStartExtractingUpdate()
        driver.showUpdaterError(failure, acknowledgement: {})
        #expect(appUpdate.status == .failed(release))

        driver.found(release, stage: .installing, reply: { _ in })
        appUpdate.install()
        driver.showUpdaterError(failure, acknowledgement: {})
        #expect(appUpdate.status == .failed(release))
    }

    @Test func aVisibleDialog_showsTheFailureItself() {
        isDialogVisible = true
        failTheDownload()
        #expect(appUpdate.status == .failed(release))
        #expect(toasts == [])
    }

    @Test func aFailure_retiresTheOldReply() {
        let replies = Replies()
        driver.found(release, stage: .notDownloaded, reply: replies.reply)
        appUpdate.install()
        driver.showUpdaterError(failure, acknowledgement: {})
        appUpdate.install()
        appUpdate.skip()
        #expect(replies.choices == [.install])
        #expect(appUpdate.status == .failed(release))
    }

    @Test func aRetry_waitsForTheOldSessionToClose_andTheOldCleanupNeverErasesIt() {
        failTheDownload()
        appUpdate.retry()
        #expect(appUpdate.status == .retrying(release), "pending shows at once")
        #expect(checker.checks == 0)

        driver.dismissUpdateInstallation()
        #expect(appUpdate.status == .retrying(release))
        #expect(checker.checks == 0, "Sparkle still holds the session")

        finishTheSession()
        #expect(checker.checks == 1)
        #expect(appUpdate.status == .retrying(release))
    }

    @Test func aRetryWhileSparkleSchedulesItsNextCheck_startsOnceThatCloses() {
        failTheDownload()
        closeTheSession()
        checker.sessionInProgress = true
        appUpdate.sessionChanged()
        appUpdate.retry()
        #expect(checker.checks == 0)

        finishTheSession()
        #expect(checker.checks == 1)
    }

    @Test func repeatedRetries_runOneCheck() {
        failTheDownload()
        appUpdate.retry()
        appUpdate.retry()
        closeTheSession()
        appUpdate.retry()
        appUpdate.sessionChanged()
        #expect(checker.checks == 1)
    }

    @Test func theSameRelease_resumesOnItsFreshReply() {
        for stage in [SPUUserUpdateStage.notDownloaded, .downloaded] {
            retryAfterAFailure()
            let fresh = Replies()
            driver.found(release, stage: stage, reply: fresh.reply)
            #expect(fresh.choices == [.install], "stage \(stage.rawValue)")
            appUpdate.install()
            #expect(fresh.choices == [.install], "the resumed reply is spent")
        }
        #expect(appUpdate.status == .preparing(release, fraction: nil))
    }

    @Test func aReleaseReadyToInstall_isNeverRelaunchedByARetry() {
        retryAfterAFailure()
        let fresh = Replies()
        driver.found(release, stage: .installing, reply: fresh.reply)
        #expect(fresh.choices.isEmpty)
        #expect(appUpdate.status == .ready(release))
    }

    @Test func aDifferentRelease_isOfferedForReview() {
        retryAfterAFailure()
        let newer = AppUpdate.Release(version: "9.9.10", notes: [], notesURL: nil, isCritical: false)
        let fresh = Replies()
        driver.found(newer, stage: .notDownloaded, reply: fresh.reply)
        #expect(fresh.choices.isEmpty)
        #expect(appUpdate.status == .available(newer))
    }

    @Test func anUnnamedFailure_offersWhatTheRetryFinds() {
        driver.showDownloadInitiated(cancellation: {})
        driver.showUpdaterError(failure, acknowledgement: {})
        #expect(appUpdate.status == .failed(nil))
        closeTheSession()
        appUpdate.retry()
        let fresh = Replies()
        driver.found(release, stage: .notDownloaded, reply: fresh.reply)
        #expect(fresh.choices.isEmpty)
        #expect(appUpdate.status == .available(release))
    }

    @Test func aMissingRelease_clearsTheOffer_andReportsTheCheck() {
        retryAfterAFailure()
        driver.showUpdateNotFoundWithError(failure, acknowledgement: {})
        closeTheSession()
        #expect(appUpdate.status == .upToDate)
        #expect(toasts == [ZenUpdateDriver.upToDateNotice.title])
    }

    @Test func aFailedCheck_leavesRetryAvailable() {
        retryAfterAFailure()
        driver.showUpdaterError(failure, acknowledgement: {})
        closeTheSession()
        #expect(appUpdate.status == .failed(release))
        #expect(toasts == [ZenUpdateDriver.checkFailedNotice.title])

        appUpdate.retry()
        #expect(checker.checks == 2)
    }

    @Test func aCheckDismissedWithoutAResult_leavesRetryAvailable() {
        retryAfterAFailure()
        closeTheSession()
        #expect(appUpdate.status == .failed(release))
    }

    @Test func aBackgroundFailure_neverTouchesAStandingFailure() {
        failTheDownload()
        closeTheSession()
        toasts = []
        driver.showUpdaterError(failure, acknowledgement: {})
        #expect(appUpdate.status == .failed(release))
        #expect(toasts == [])
    }
}
