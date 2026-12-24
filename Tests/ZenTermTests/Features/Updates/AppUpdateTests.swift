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
        XCTAssertEqual(appUpdate.status, .preparing(release, fraction: nil), "the download's fraction is dropped")
        driver.showExtractionReceivedProgress(0.5)
        XCTAssertEqual(appUpdate.status, .preparing(release, fraction: 0.5))
    }

    func test_aNewDownload_countsFromZero() {
        driver.found(release, stage: .notDownloaded, reply: { _ in })
        driver.showDownloadInitiated(cancellation: {})
        driver.showDownloadDidReceiveExpectedContentLength(200)
        driver.showDownloadDidReceiveData(ofLength: 150)

        driver.showDownloadInitiated(cancellation: {})
        XCTAssertEqual(appUpdate.status, .downloading(release, fraction: nil))
        driver.showDownloadDidReceiveExpectedContentLength(100)
        driver.showDownloadDidReceiveData(ofLength: 50)
        XCTAssertEqual(appUpdate.status, .downloading(release, fraction: 0.5))
    }

    func test_anUnknownLength_hasNoFraction() {
        driver.found(release, stage: .notDownloaded, reply: { _ in })
        driver.showDownloadInitiated(cancellation: {})
        driver.showDownloadDidReceiveData(ofLength: 50)
        XCTAssertEqual(appUpdate.status, .downloading(release, fraction: nil))
        driver.showDownloadDidReceiveExpectedContentLength(0)
        driver.showDownloadDidReceiveData(ofLength: 50)
        XCTAssertEqual(appUpdate.status, .downloading(release, fraction: nil))
    }

    func test_fractionsPastTheEnds_areClamped() {
        driver.found(release, stage: .notDownloaded, reply: { _ in })
        driver.showDownloadInitiated(cancellation: {})
        driver.showDownloadDidReceiveExpectedContentLength(100)
        driver.showDownloadDidReceiveData(ofLength: 150)
        XCTAssertEqual(appUpdate.status, .downloading(release, fraction: 1))
        driver.showExtractionReceivedProgress(1.5)
        XCTAssertEqual(appUpdate.status, .preparing(release, fraction: 1))
        driver.showExtractionReceivedProgress(-1)
        XCTAssertEqual(appUpdate.status, .preparing(release, fraction: 0))
    }

    func test_aSessionWithNoRelease_neverNamesOne_andAdoptsTheRealOne() {
        driver.showDownloadInitiated(cancellation: {})
        XCTAssertEqual(appUpdate.status, .downloading(nil, fraction: nil))
        driver.showDownloadDidStartExtractingUpdate()
        XCTAssertEqual(appUpdate.status, .preparing(nil, fraction: nil))
        driver.showReady(toInstallAndRelaunch: { _ in })
        XCTAssertEqual(appUpdate.status, .ready(nil))

        driver.found(release, stage: .installing, reply: { _ in })
        XCTAssertEqual(appUpdate.status, .ready(release))
    }

    func test_install_movesTheStatus_beforeTheReplyGoesOut() {
        for (stage, expected) in [
            (SPUUserUpdateStage.notDownloaded, AppUpdate.Status.downloading(release, fraction: nil)),
            (.downloaded, .preparing(release, fraction: nil)),
        ] {
            let seen = expectation(description: "stage \(stage.rawValue)")
            driver.found(release, stage: stage) { [appUpdate] _ in
                MainActor.assumeIsolated { XCTAssertEqual(appUpdate?.status, expected) }
                seen.fulfill()
            }
            appUpdate.install()
            wait(for: [seen], timeout: 1)
        }
    }

    func test_theReadyReply_isItsOwn_andIsSpentOnce() {
        let offer = Replies()
        let ready = Replies()
        driver.found(release, stage: .notDownloaded, reply: offer.reply)
        appUpdate.install()
        driver.showDownloadInitiated(cancellation: {})
        appUpdate.install()
        driver.showReady(toInstallAndRelaunch: ready.reply)
        appUpdate.skip()
        appUpdate.install()
        appUpdate.install()
        XCTAssertEqual(offer.choices, [.install])
        XCTAssertEqual(ready.choices, [.install])
    }

    func test_aSecurityUpdate_cannotBeSkipped() {
        let critical = AppUpdate.Release(version: "9.9.9", notes: [], notesURL: nil, isCritical: true)
        let replies = Replies()
        driver.found(critical, stage: .notDownloaded, reply: replies.reply)
        appUpdate.skip()
        XCTAssertEqual(replies.choices, [])
        XCTAssertEqual(appUpdate.status, .available(critical))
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
    }

    func test_skip_clearsTheStatusAtOnce() {
        driver.found(release, stage: .notDownloaded, reply: { _ in })
        appUpdate.skip()
        XCTAssertNil(appUpdate.status)
        driver.dismissUpdateInstallation()
        XCTAssertNil(appUpdate.status)
    }

    func test_aSpentReply_isNeverReused() {
        let replies = Replies()
        driver.found(release, stage: .notDownloaded, reply: replies.reply)
        appUpdate.install()
        appUpdate.install()
        appUpdate.skip()
        XCTAssertEqual(replies.choices, [.install])
    }

    func test_aSkippedRelease_isNotCarriedIntoTheNextSession() {
        driver.found(release, stage: .notDownloaded, reply: { _ in })
        appUpdate.skip()
        driver.dismissUpdateInstallation()
        driver.showReady(toInstallAndRelaunch: { _ in })
        XCTAssertNotEqual(appUpdate.status?.release, release)
    }

    func test_theSessionEnding_spendsTheReply() {
        let replies = Replies()
        driver.showReady(toInstallAndRelaunch: replies.reply)
        driver.dismissUpdateInstallation()
        appUpdate.install()
        XCTAssertEqual(replies.choices, [])
        XCTAssertNil(appUpdate.status)
    }

    private func relaunchRefused(retries: @escaping () -> Void) -> Replies {
        let replies = Replies()
        driver.found(release, stage: .downloaded, reply: replies.reply)
        appUpdate.install()
        driver.showInstallingUpdate(withApplicationTerminated: false, retryTerminatingApplication: retries)
        return replies
    }

    func test_relaunchAfterARefusedQuit_asksToQuitAgain_everyTime() {
        var retries = 0
        let replies = relaunchRefused { retries += 1 }

        appUpdate.install()
        appUpdate.install()

        XCTAssertEqual(retries, 2)
        XCTAssertEqual(replies.choices, [.install], "the spent reply is never reused")
        XCTAssertEqual(appUpdate.status, .ready(release), "the card keeps offering Relaunch")
    }

    func test_aTerminatedApp_isNeverAskedToQuitAgain() {
        var retries = 0
        driver.found(release, stage: .downloaded, reply: { _ in })
        appUpdate.install()
        driver.showInstallingUpdate(withApplicationTerminated: true) { retries += 1 }

        appUpdate.install()

        XCTAssertEqual(retries, 0)
    }

    func test_theSessionEnding_dropsTheQuitRetry() {
        var retries = 0
        _ = relaunchRefused { retries += 1 }

        driver.dismissUpdateInstallation()
        appUpdate.install()

        XCTAssertEqual(retries, 0)
        XCTAssertNil(appUpdate.status)
    }

    func test_everyChange_isAnnounced() {
        let announced = expectation(forNotification: .appUpdateDidChange, object: appUpdate)
        driver.found(release, stage: .notDownloaded, reply: { _ in })
        wait(for: [announced], timeout: 1)
    }
}
