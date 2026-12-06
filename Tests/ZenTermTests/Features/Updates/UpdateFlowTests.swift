import Sparkle
import XCTest

@testable import ZenTerm

@MainActor
final class UpdateFlowTests: XCTestCase {
    private nonisolated final class Replies: @unchecked Sendable {
        var choices: [SPUUserUpdateChoice] = []
        var reply: AppUpdate.Reply { { [self] in choices.append($0) } }
    }

    private let release = AppUpdate.Release(version: "9.9.9", notes: [], notesURL: nil, isCritical: false)
    private var appUpdate: AppUpdate!
    private var flow: UpdateFlow!

    override func setUp() {
        super.setUp()
        appUpdate = AppUpdate()
        flow = UpdateFlow(appUpdate: appUpdate)
    }

    func test_install_withALiveReply_answersInstallOnce() {
        let replies = Replies()
        appUpdate.found(release, stage: .notDownloaded, reply: replies.reply)

        flow.install()
        flow.install()

        XCTAssertEqual(replies.choices, [.install])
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

    func test_skip_answersSkip() {
        let replies = Replies()
        appUpdate.found(release, stage: .notDownloaded, reply: replies.reply)

        flow.skip()

        XCTAssertEqual(replies.choices, [.skip])
    }

    func test_later_answersDismiss_andLeavesNoOffer() {
        let replies = Replies()
        appUpdate.found(release, stage: .downloaded, reply: replies.reply)

        flow.later()

        XCTAssertEqual(replies.choices, [.dismiss])
        XCTAssertNil(flow.offer)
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
}
