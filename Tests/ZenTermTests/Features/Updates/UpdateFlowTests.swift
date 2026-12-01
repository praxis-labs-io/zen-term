import Sparkle
import XCTest

@testable import ZenTerm

@MainActor
final class UpdateFlowTests: XCTestCase {
    private final class Replies: @unchecked Sendable {
        var choices: [SPUUserUpdateChoice] = []
        var reply: AppUpdate.Reply { { [self] in choices.append($0) } }
    }

    private let release = AppUpdate.Release(version: "9.9.9", notes: [], notesURL: nil, isCritical: false)
    private var appUpdate: AppUpdate!
    private var flow: UpdateFlow!
    private var checks = 0

    override func setUp() {
        super.setUp()
        appUpdate = AppUpdate()
        flow = UpdateFlow(appUpdate: appUpdate) { [unowned self] in checks += 1 }
    }

    func test_install_withALiveReply_answersInstallOnce_andChecksNothing() {
        let replies = Replies()
        appUpdate.found(release, stage: .notDownloaded, reply: replies.reply)

        flow.install()

        XCTAssertEqual(replies.choices, [.install])
        XCTAssertEqual(checks, 0)
        XCTAssertFalse(flow.isChecking)
    }

    func test_installAfterLater_checksAgain_thenInstallsWhatTheCheckFinds() {
        let first = Replies()
        appUpdate.found(release, stage: .notDownloaded, reply: first.reply)
        flow.later()
        appUpdate.sessionEnded()

        flow.install()

        XCTAssertEqual(checks, 1, "a spent reply has to be replaced by a fresh check")
        XCTAssertTrue(flow.isChecking, "the card reads Checking… while Sparkle looks")

        let second = Replies()
        appUpdate.found(release, stage: .notDownloaded, reply: second.reply)

        XCTAssertEqual(second.choices, [.install], "the click asked for an install, so the fresh offer is answered")
        XCTAssertFalse(flow.isChecking)
    }

    func test_aCheckThatFindsNothing_endsChecking_withoutAnswering() {
        appUpdate.found(release, stage: .notDownloaded, reply: { _ in })
        flow.later()
        appUpdate.sessionEnded()
        flow.install()

        appUpdate.notFound(userInitiated: true)
        appUpdate.sessionEnded()

        XCTAssertFalse(flow.isChecking)
        XCTAssertNil(flow.offer, "up to date is a toast, not a card")
    }

    func test_install_leavesTheReadyReplyToTheUser() {
        appUpdate.found(release, stage: .notDownloaded, reply: { _ in })

        flow.install()
        let ready = Replies()
        appUpdate.ready(reply: ready.reply)

        XCTAssertEqual(ready.choices, [], "Update alone never quits ZenTerm")
        XCTAssertEqual(flow.offer, .ready(release))
    }

    func test_installOnAReadyUpdate_relaunches() {
        let replies = Replies()
        appUpdate.found(release, stage: .downloaded, reply: replies.reply)

        flow.install()

        XCTAssertEqual(replies.choices, [.install])
    }

    func test_offer_isEmptyForUpToDateAndCouldNotCheck() {
        appUpdate.notFound(userInitiated: true)
        XCTAssertNil(flow.offer)
        appUpdate.failed(userInitiated: true)
        XCTAssertNil(flow.offer)
    }

    func test_everyChange_isAnnounced() {
        let announced = expectation(forNotification: .updateFlowDidChange, object: flow)
        appUpdate.found(release, stage: .notDownloaded, reply: { _ in })
        wait(for: [announced], timeout: 1)
    }

    private func holdAfterLater(stage: SPUUserUpdateStage = .notDownloaded) {
        appUpdate.found(release, stage: stage, reply: { _ in })
        flow.later()
        appUpdate.sessionEnded()
    }

    func test_skipAfterLater_checksAgain_thenSkipsWhatTheCheckFinds() {
        holdAfterLater()

        flow.skip()

        XCTAssertEqual(checks, 1, "a held offer has no reply to skip with")
        let fresh = Replies()
        appUpdate.found(release, stage: .notDownloaded, reply: fresh.reply)
        XCTAssertEqual(fresh.choices, [.skip])
    }

    func test_relaunchAfterLater_checksAgain_thenRelaunches() {
        holdAfterLater(stage: .downloaded)

        flow.relaunch()

        XCTAssertEqual(checks, 1)
        XCTAssertTrue(flow.isChecking)
        let fresh = Replies()
        appUpdate.found(release, stage: .downloaded, reply: fresh.reply)
        XCTAssertEqual(fresh.choices, [.install], "the press asked for the relaunch, so the fresh reply gets it")
    }

    func test_later_cancelsAChoiceWaitingOnACheck() {
        holdAfterLater()
        flow.install()

        flow.later()
        let fresh = Replies()
        appUpdate.found(release, stage: .notDownloaded, reply: fresh.reply)

        XCTAssertEqual(fresh.choices, [], "Later took the install back")
        XCTAssertFalse(flow.isChecking)
    }

    func test_aSecondPressWhileChecking_replacesTheChoice_withoutCheckingAgain() {
        holdAfterLater()
        flow.install()

        flow.skip()
        let fresh = Replies()
        appUpdate.found(release, stage: .notDownloaded, reply: fresh.reply)

        XCTAssertEqual(checks, 1)
        XCTAssertEqual(fresh.choices, [.skip])
    }
}
