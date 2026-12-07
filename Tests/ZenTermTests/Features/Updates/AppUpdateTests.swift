import Sparkle
import XCTest

@testable import ZenTerm

@MainActor
final class AppUpdateTests: XCTestCase {
    private nonisolated final class Replies: @unchecked Sendable {
        var choices: [SPUUserUpdateChoice] = []
        var reply: AppUpdate.Reply { { [self] in choices.append($0) } }
    }

    private let release = AppUpdate.Release(
        version: "9.9.9", notes: ["Faster startup"], notesURL: nil, isCritical: false)
    private let failure = NSError(domain: "test", code: 1)

    private var appUpdate: AppUpdate!
    private var driver: ZenUpdateDriver!
    private var notices: [String] = []

    override func setUp() {
        super.setUp()
        appUpdate = AppUpdate()
        driver = ZenUpdateDriver()
        driver.appUpdate = appUpdate
        driver.announce = { [unowned self] in notices.append($0.title) }
    }

    func test_found_notDownloaded_isAvailable() {
        driver.found(release, stage: .notDownloaded, reply: { _ in })
        XCTAssertEqual(appUpdate.status, .available(release))
        XCTAssertTrue(appUpdate.isInFlight)
    }

    func test_found_downloadedOrInstalling_isReady() {
        for stage in [SPUUserUpdateStage.downloaded, .installing] {
            driver.found(release, stage: stage, reply: { _ in })
            XCTAssertEqual(appUpdate.status, .ready(release), "stage \(stage.rawValue)")
        }
    }

    func test_found_carriesTheCriticalFlag() {
        let critical = AppUpdate.Release(version: "9.9.9", notes: [], notesURL: nil, isCritical: true)
        driver.found(critical, stage: .notDownloaded, reply: { _ in })
        XCTAssertEqual(appUpdate.status?.release?.isCritical, true)
    }

    func test_downloadCallbacks_areDownloadingTheFoundRelease() {
        driver.found(release, stage: .notDownloaded, reply: { _ in })
        driver.showDownloadInitiated(cancellation: {})
        XCTAssertEqual(appUpdate.status, .downloading(release, fraction: nil))
        driver.showDownloadDidReceiveExpectedContentLength(200)
        driver.showDownloadDidReceiveData(ofLength: 50)
        XCTAssertEqual(appUpdate.status, .downloading(release, fraction: 0.25))
        driver.showDownloadDidStartExtractingUpdate()
        XCTAssertEqual(appUpdate.status, .downloading(release, fraction: nil))
        driver.showExtractionReceivedProgress(0.5)
        XCTAssertEqual(appUpdate.status, .downloading(release, fraction: 0.5))
        XCTAssertTrue(appUpdate.isInFlight)
    }

    func test_showReady_isReadyForTheFoundRelease() {
        driver.found(release, stage: .notDownloaded, reply: { _ in })
        driver.showDownloadInitiated(cancellation: {})
        driver.showReady(toInstallAndRelaunch: { _ in })
        XCTAssertEqual(appUpdate.status, .ready(release))
    }

    func test_userInitiatedNotFound_isUpToDate_andSurvivesTheSessionEnding() {
        driver.showUserInitiatedUpdateCheck(cancellation: {})
        driver.showUpdateNotFoundWithError(failure, acknowledgement: {})
        driver.dismissUpdateInstallation()
        XCTAssertEqual(appUpdate.status, .upToDate)
        XCTAssertFalse(appUpdate.isInFlight)
        XCTAssertEqual(notices, [ZenUpdateDriver.upToDateNotice.title])
    }

    func test_userInitiatedError_isCouldNotCheck() {
        driver.showUserInitiatedUpdateCheck(cancellation: {})
        driver.showUpdaterError(failure, acknowledgement: {})
        driver.dismissUpdateInstallation()
        XCTAssertEqual(appUpdate.status, .couldNotCheck)
        XCTAssertEqual(notices, [ZenUpdateDriver.checkFailedNotice.title])
    }

    func test_backgroundNotFoundAndError_holdNothing() {
        driver.showUpdateNotFoundWithError(failure, acknowledgement: {})
        XCTAssertNil(appUpdate.status)
        driver.showUpdaterError(failure, acknowledgement: {})
        XCTAssertNil(appUpdate.status)
        XCTAssertEqual(notices, [])
    }

    func test_installed_holdsNothing() {
        driver.found(release, stage: .downloaded, reply: { _ in })
        driver.showUpdateInstalledAndRelaunched(true, acknowledgement: {})
        XCTAssertNil(appUpdate.status)
        XCTAssertFalse(appUpdate.isInFlight)
    }

    func test_later_putsTheUpdateAway_atOnce_andOnceTheSessionEnds() {
        for stage in [SPUUserUpdateStage.notDownloaded, .downloaded] {
            let replies = Replies()
            driver.found(release, stage: stage, reply: replies.reply)
            appUpdate.answer(.dismiss)
            XCTAssertEqual(replies.choices, [.dismiss], "\(stage)")
            XCTAssertNil(appUpdate.status, "\(stage): Later clears the status before the session ends")
            driver.dismissUpdateInstallation()
            XCTAssertNil(appUpdate.status, "\(stage)")
            XCTAssertFalse(appUpdate.isInFlight, "\(stage)")
        }
    }

    func test_skip_clearsTheStatusOnceTheSessionEnds() {
        driver.found(release, stage: .notDownloaded, reply: { _ in })
        appUpdate.answer(.skip)
        driver.dismissUpdateInstallation()
        XCTAssertNil(appUpdate.status)
    }

    func test_aSpentReply_isNeverReused() {
        let replies = Replies()
        driver.found(release, stage: .notDownloaded, reply: replies.reply)
        appUpdate.answer(.install)
        appUpdate.answer(.install)
        appUpdate.answer(.skip)
        XCTAssertEqual(replies.choices, [.install])
    }

    func test_backgroundErrorOrNotFound_afterLater_bringsNothingBack() {
        driver.found(release, stage: .notDownloaded, reply: { _ in })
        appUpdate.answer(.dismiss)
        driver.dismissUpdateInstallation()
        driver.showUpdaterError(failure, acknowledgement: {})
        driver.dismissUpdateInstallation()
        XCTAssertNil(appUpdate.status)
        driver.showUpdateNotFoundWithError(failure, acknowledgement: {})
        driver.dismissUpdateInstallation()
        XCTAssertNil(appUpdate.status)
    }

    func test_aSkippedRelease_isNotCarriedIntoTheNextSession() {
        driver.found(release, stage: .notDownloaded, reply: { _ in })
        appUpdate.answer(.skip)
        driver.dismissUpdateInstallation()
        driver.showReady(toInstallAndRelaunch: { _ in })
        XCTAssertNotEqual(appUpdate.status?.release, release)
    }

    func test_aCheckAfterLater_offersAgain_withALiveReply() {
        driver.found(release, stage: .notDownloaded, reply: { _ in })
        appUpdate.answer(.dismiss)
        driver.dismissUpdateInstallation()

        let fresh = Replies()
        driver.found(release, stage: .notDownloaded, reply: fresh.reply)
        XCTAssertEqual(appUpdate.status, .available(release))
        appUpdate.answer(.install)
        XCTAssertEqual(fresh.choices, [.install])
    }

    func test_theSessionEnding_spendsTheReply() {
        let replies = Replies()
        driver.showReady(toInstallAndRelaunch: replies.reply)
        driver.dismissUpdateInstallation()
        appUpdate.answer(.install)
        XCTAssertEqual(replies.choices, [])
        XCTAssertNil(appUpdate.status)
    }

    private func relaunchRefused(retries: @escaping () -> Void) -> Replies {
        let replies = Replies()
        driver.found(release, stage: .downloaded, reply: replies.reply)
        appUpdate.answer(.install)
        driver.showInstallingUpdate(withApplicationTerminated: false, retryTerminatingApplication: retries)
        return replies
    }

    func test_relaunchAfterARefusedQuit_asksToQuitAgain_everyTime() {
        var retries = 0
        let replies = relaunchRefused { retries += 1 }

        appUpdate.answer(.install)
        appUpdate.answer(.install)

        XCTAssertEqual(retries, 2)
        XCTAssertEqual(replies.choices, [.install], "the spent reply is never reused")
        XCTAssertEqual(appUpdate.status, .ready(release), "the card keeps offering Relaunch")
    }

    func test_laterAfterARefusedQuit_hidesTheCard_andLeavesTheInstallToTheNextQuit() {
        var retries = 0
        let replies = relaunchRefused { retries += 1 }

        appUpdate.answer(.dismiss)

        XCTAssertNil(appUpdate.status)
        XCTAssertTrue(appUpdate.isInFlight, "Sparkle still waits to install at the next quit")
        XCTAssertEqual(replies.choices, [.install])
        XCTAssertEqual(retries, 0, "Later never asks ZenTerm to quit")
    }

    func test_aCheckAfterLaterOnARefusedQuit_bringsTheCardBack_andRelaunchAsksToQuitAgain() {
        var retries = 0
        _ = relaunchRefused { retries += 1 }
        appUpdate.answer(.dismiss)

        driver.showUpdateInFocus()

        XCTAssertEqual(appUpdate.status, .ready(release))
        appUpdate.answer(.install)
        XCTAssertEqual(retries, 1)
    }

    func test_aCheckWithNoQuitPending_changesNothing() {
        driver.found(release, stage: .downloaded, reply: { _ in })
        appUpdate.answer(.dismiss)

        driver.showUpdateInFocus()

        XCTAssertNil(appUpdate.status)
    }

    func test_aTerminatedApp_isNeverAskedToQuitAgain() {
        var retries = 0
        driver.found(release, stage: .downloaded, reply: { _ in })
        appUpdate.answer(.install)
        driver.showInstallingUpdate(withApplicationTerminated: true) { retries += 1 }

        appUpdate.answer(.install)

        XCTAssertEqual(retries, 0)
    }

    func test_theSessionEnding_dropsTheQuitRetry() {
        var retries = 0
        _ = relaunchRefused { retries += 1 }

        driver.dismissUpdateInstallation()
        appUpdate.answer(.install)

        XCTAssertEqual(retries, 0)
        XCTAssertNil(appUpdate.status)
    }

    func test_everyChange_isAnnounced() {
        let announced = expectation(forNotification: .appUpdateDidChange, object: appUpdate)
        driver.found(release, stage: .notDownloaded, reply: { _ in })
        wait(for: [announced], timeout: 1)
    }
}
