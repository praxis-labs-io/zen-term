import AppKit
import Sparkle
import TerminalKit
import XCTest

@testable import ZenTerm

@MainActor
final class UpdateCardInteractionTests: WindowTestCase {
    private nonisolated final class Replies: @unchecked Sendable {
        var choices: [SPUUserUpdateChoice] = []
        var reply: AppUpdate.Reply { { [self] in choices.append($0) } }
    }

    private let release = AppUpdate.Release(
        version: "9.9.9", notes: ["Find keeps its place", "Floats reopen at size"],
        notesURL: URL(string: "https://example.com/notes"), isCritical: false)
    private var originalOverride: (() -> TerminalSurface)?
    private var controllers: [WindowController] = []
    private var appUpdate: AppUpdate!
    private var flow: UpdateFlow!

    override func setUp() {
        super.setUp()
        originalOverride = TerminalSurfaceFactory.makeOverride
        TerminalSurfaceFactory.makeOverride = { RecordingSurface() }
        Motion.isReduceMotionEnabled = { true }
        appUpdate = AppUpdate()
        flow = UpdateFlow(appUpdate: appUpdate)
    }

    override func tearDownWithError() throws {
        for controller in controllers { controller.windowWillClose(Notification(name: NSWindow.willCloseNotification)) }
        controllers = []
        TerminalSurfaceFactory.makeOverride = originalOverride
        try super.tearDownWithError()
    }

    private func makeWindow() -> WindowController {
        let wc = WindowController(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), initialCWD: nil)
        wc.updateFlow = flow
        wc.window.contentView?.layoutSubtreeIfNeeded()
        controllers.append(wc)
        return wc
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func button(_ title: String, in view: NSView) -> AppButton? {
        descendants(of: view).compactMap { $0 as? AppButton }.first {
            $0.attributedTitle.string.hasPrefix(title)
        }
    }

    private func texts(in view: NSView) -> [String] {
        descendants(of: view).compactMap { ($0 as? NSTextField)?.stringValue }
    }

    private func card(in wc: WindowController) throws -> UpdateCardView {
        try XCTUnwrap(wc.sidebarColumn.updateCard, "no update card in the sidebar")
    }

    func test_anOffer_showsTheCardInEveryWindow_andTheCardLeavesWithIt() throws {
        let first = makeWindow()
        let second = makeWindow()

        appUpdate.found(release, stage: .notDownloaded, reply: { _ in })

        XCTAssertEqual(try card(in: first).titleForTesting, "ZenTerm 9.9.9")
        XCTAssertEqual(try card(in: second).titleForTesting, "ZenTerm 9.9.9")

        appUpdate.installed()

        XCTAssertNil(first.sidebarColumn.updateCard)
        XCTAssertNil(second.sidebarColumn.updateCard)
    }

    func test_aWindowOpenedLater_showsTheStandingOffer() throws {
        appUpdate.found(release, stage: .notDownloaded, reply: { _ in })

        let wc = makeWindow()

        XCTAssertEqual(try card(in: wc).titleForTesting, "ZenTerm 9.9.9")
    }

    func test_upToDateAndCouldNotCheck_showNoCard() {
        let wc = makeWindow()
        appUpdate.notFound(userInitiated: true)
        XCTAssertNil(wc.sidebarColumn.updateCard, "up to date is a toast")
        appUpdate.failed(userInitiated: true)
        XCTAssertNil(wc.sidebarColumn.updateCard, "couldn't check is a toast")
    }

    func test_update_sendsOneInstall() throws {
        let wc = makeWindow()
        let replies = Replies()
        appUpdate.found(release, stage: .notDownloaded, reply: replies.reply)

        let update = try XCTUnwrap(button("Update", in: try card(in: wc)))
        update.performClick(nil)
        update.performClick(nil)

        XCTAssertEqual(replies.choices, [.install])
    }

    func test_later_sendsDismiss_andPutsTheCardAway_whenOfferedAndWhenReady() throws {
        let wc = makeWindow()
        for stage in [SPUUserUpdateStage.notDownloaded, .downloaded] {
            let replies = Replies()
            appUpdate.found(release, stage: stage, reply: replies.reply)

            try XCTUnwrap(button("Later", in: try card(in: wc)), "\(stage)").performClick(nil)

            XCTAssertEqual(replies.choices, [.dismiss], "\(stage)")
            XCTAssertNil(wc.sidebarColumn.updateCard, "\(stage): Later puts the card away")
            appUpdate.sessionEnded()
            XCTAssertNil(wc.sidebarColumn.updateCard, "\(stage): it stays away once the session ends")
        }
    }

    func test_aCheckAfterLater_bringsTheCardBack() throws {
        let wc = makeWindow()
        appUpdate.found(release, stage: .notDownloaded, reply: { _ in })
        try XCTUnwrap(button("Later", in: try card(in: wc))).performClick(nil)
        appUpdate.sessionEnded()

        let replies = Replies()
        appUpdate.found(release, stage: .notDownloaded, reply: replies.reply)
        try XCTUnwrap(button("Update", in: try card(in: wc))).performClick(nil)

        XCTAssertEqual(replies.choices, [.install], "the fresh offer carries a live reply")
    }

    func test_theChangeCount_opensTheListInTheCard() throws {
        let wc = makeWindow()
        appUpdate.found(release, stage: .notDownloaded, reply: { _ in })
        let card = try card(in: wc)
        XCTAssertFalse(texts(in: card).contains { $0.contains("Find keeps its place") }, "premise: closed")

        try XCTUnwrap(button("2 Changes", in: card)).performClick(nil)

        XCTAssertTrue(texts(in: card).contains { $0.contains("Find keeps its place") })
        XCTAssertEqual(descendants(of: card).filter { $0 is BulletLabel }.count, 2, "each note hangs at its text")
        XCTAssertNotNil(button("Full Notes", in: card))
    }

    func test_downloading_givesTheButtonsWayToProgress() throws {
        let wc = makeWindow()
        appUpdate.found(release, stage: .notDownloaded, reply: { _ in })

        appUpdate.downloading(fraction: 0.45)

        let card = try card(in: wc)
        XCTAssertNil(button("Update", in: card))
        XCTAssertNil(button("Later", in: card))
        XCTAssertTrue(texts(in: card).contains("45%"))
        XCTAssertNotNil(card.progressBarForTesting.superview)
    }

    func test_aDownloadWithNoRelease_namesTheDownload_notTheInstalledVersion() throws {
        let wc = makeWindow()

        appUpdate.downloading(fraction: 0.2)

        let card = try card(in: wc)
        XCTAssertEqual(card.titleForTesting, "Downloading Update")
    }

    func test_ready_relaunchSendsInstall() throws {
        let wc = makeWindow()
        let replies = Replies()
        appUpdate.found(release, stage: .downloaded, reply: replies.reply)

        let card = try card(in: wc)
        XCTAssertEqual(card.titleForTesting, "9.9.9 Is Ready")
        try XCTUnwrap(button("Relaunch", in: card)).performClick(nil)

        XCTAssertEqual(replies.choices, [.install])
    }

    func test_aCriticalOffer_leadsWithTheSecurityLine() throws {
        let wc = makeWindow()
        let critical = AppUpdate.Release(version: "9.9.9", notes: [], notesURL: nil, isCritical: true)

        appUpdate.found(critical, stage: .notDownloaded, reply: { _ in })

        let card = try card(in: wc)
        XCTAssertTrue(texts(in: card).contains("Security update \u{00B7}"))
        XCTAssertNotNil(button("Full Notes", in: card), "a critical offer with no bullets still reaches its notes")
    }

    func test_expanding_replacesTheChangeLine_withTheNotes() throws {
        let wc = makeWindow()
        appUpdate.found(release, stage: .notDownloaded, reply: { _ in })
        let card = try card(in: wc)
        try XCTUnwrap(button("2 Changes", in: card)).performClick(nil)

        XCTAssertNil(button("2 Changes", in: card), "the change line gives way to the notes")
        XCTAssertEqual(descendants(of: card).filter { $0 is BulletLabel }.count, 2)
        XCTAssertNotNil(button("Full Notes", in: card))
    }

    func test_aNewRelease_collapsesTheNotes_andBringsTheChangeLineBack() throws {
        let wc = makeWindow()
        appUpdate.found(release, stage: .notDownloaded, reply: { _ in })
        let card = try card(in: wc)
        try XCTUnwrap(button("2 Changes", in: card)).performClick(nil)
        XCTAssertNil(button("2 Changes", in: card), "premise: expanded")

        let newer = AppUpdate.Release(
            version: "9.9.10", notes: ["One fix"], notesURL: nil, isCritical: false)
        appUpdate.found(newer, stage: .notDownloaded, reply: { _ in })

        XCTAssertNotNil(button("1 Change", in: try self.card(in: wc)))
        XCTAssertTrue(descendants(of: try self.card(in: wc)).filter { $0 is BulletLabel }.isEmpty)
    }

}
