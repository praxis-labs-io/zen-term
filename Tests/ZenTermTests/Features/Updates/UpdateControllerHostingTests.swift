import AppKit
import Sparkle
import TerminalKit
import XCTest

@testable import ZenTerm

@MainActor
final class UpdateControllerHostingTests: WindowTestCase {
    private var originalOverride: (() -> TerminalSurface)?
    private var controller: WindowController?
    private let release = AppUpdate.Release(version: "9.9.9", notes: [], notesURL: nil, isCritical: false)

    override func setUp() {
        super.setUp()
        originalOverride = TerminalSurfaceFactory.makeOverride
        TerminalSurfaceFactory.makeOverride = { RecordingSurface() }
    }

    override func tearDown() {
        controller?.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        controller = nil
        TerminalSurfaceFactory.makeOverride = originalOverride
        super.tearDown()
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func cardTitles(in wc: WindowController) -> [String] {
        guard let root = wc.window.contentView else { return [] }
        return descendants(of: root)
            .compactMap { $0 as? UpdateCardView }
            .flatMap { descendants(of: $0).compactMap { ($0 as? NSTextField)?.stringValue } }
    }

    func test_readyMorphsInPlace_whenKeyWindowIsForeign() {
        let wc = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), initialCWD: nil)
        controller = wc

        var keyWindowIsOurs = true
        let update = UpdateController(keyController: { keyWindowIsOurs ? wc : nil })

        update.appUpdate.found(release, stage: .notDownloaded, reply: { _ in })
        XCTAssertTrue(
            cardTitles(in: wc).contains { $0.contains("9.9.9 Is Available") },
            "the available card should be showing: \(cardTitles(in: wc))")

        keyWindowIsOurs = false
        update.appUpdate.ready(reply: { _ in })

        let titles = cardTitles(in: wc)
        XCTAssertTrue(titles.contains { $0.contains("Ready to Install") }, "\(titles)")
        XCTAssertFalse(titles.contains { $0.contains("Is Available") }, "stale card not replaced: \(titles)")
    }

    func test_clickingInstallTwice_repliesOnce() throws {
        final class Replies: @unchecked Sendable { var choices: [SPUUserUpdateChoice] = [] }
        let wc = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), initialCWD: nil)
        controller = wc
        let update = UpdateController(keyController: { wc })
        var freshChecks = 0
        update.appUpdate.onNeedsFreshReply = { freshChecks += 1 }
        let replies = Replies()
        update.appUpdate.found(release, stage: .notDownloaded, reply: { replies.choices.append($0) })

        let install = try XCTUnwrap(installButton(in: wc), "the available card should show Install")
        install.performClick(nil)
        install.performClick(nil)

        XCTAssertEqual(replies.choices, [.install])
        XCTAssertEqual(freshChecks, 0, "a double click inside the open session is not a new check")
    }

    func test_sessionEnding_tearsTheCardDown_evenWhenTheStatusStays() throws {
        let wc = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), initialCWD: nil)
        controller = wc
        let update = UpdateController(keyController: { wc })
        update.appUpdate.found(release, stage: .notDownloaded, reply: { _ in })
        let root = try XCTUnwrap(wc.window.contentView)
        let card = try XCTUnwrap(descendants(of: root).lazy.compactMap { $0 as? UpdateCardView }.first)
        let center = NSPoint(x: card.frame.midX, y: card.frame.midY)
        XCTAssertNotNil(card.hitTest(center), "a live card takes clicks")

        update.appUpdate.answer(.dismiss)
        update.appUpdate.sessionEnded()

        XCTAssertEqual(update.appUpdate.status, .available(release))
        XCTAssertNil(card.hitTest(center), "Later must take the card down as it does today")
    }

    private func installButton(in wc: WindowController) -> AppButton? {
        guard let root = wc.window.contentView else { return nil }
        return descendants(of: root).lazy.compactMap { $0 as? AppButton }.first { $0.title == "Install" }
    }

    func test_inertNotice_fitsTheToastWrapColumn() throws {
        for line in try XCTUnwrap(UpdateController.inertNotice.message).split(separator: "\n") {
            let width = (String(line) as NSString)
                .size(withAttributes: [.font: ToastView.messageFont]).width
            XCTAssertLessThanOrEqual(
                width, ToastView.messageMaxWidth,
                "wraps at \(Int(width))pt > \(Int(ToastView.messageMaxWidth))pt: \(line)")
        }
    }
}
