import AppKit
import Sparkle
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class UpdateNotesInteractionTests: WindowTestCase {
    private nonisolated final class Replies: @unchecked Sendable {
        var choices: [SPUUserUpdateChoice] = []
        var reply: AppUpdate.Reply { { [self] in choices.append($0) } }
    }

    private let release = AppUpdate.Release(
        version: "9.9.9", notes: ["Find keeps its place"], notesURL: URL(string: "https://example.com/notes"),
        isCritical: false)
    private var originalOverride: (() -> TerminalSurface)?
    private var controllers: [WindowController] = []
    private var appUpdate: AppUpdate!
    private var flow: UpdateFlow!

    override func setUp() {
        super.setUp()
        originalOverride = TerminalSurfaceFactory.makeOverride
        TerminalSurfaceFactory.makeOverride = { RecordingSurface() }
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

    private func openNotes(in wc: WindowController) throws -> UpdateNotesOverlay {
        let card = try XCTUnwrap(wc.updateCard)
        try XCTUnwrap(button("1 Change", in: card)).performClick(nil)
        try XCTUnwrap(button("Full Notes", in: card)).performClick(nil)
        return try XCTUnwrap(wc.updateNotes, "Full Notes opened no page")
    }

    private func dim(in wc: WindowController) -> ModalDimView? {
        descendants(of: wc.window.contentView!).compactMap { $0 as? ModalDimView }.first
    }

    private func click(_ view: NSView) throws {
        let point = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        let event = try XCTUnwrap(
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0,
                windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1,
                pressure: 1))
        view.mouseDown(with: event)
        view.mouseUp(with: event)
    }

    func test_fullNotes_opensThePageInThatWindow_andDimsIt() throws {
        let wc = makeWindow()
        let other = makeWindow()
        appUpdate.found(release, stage: .notDownloaded, reply: { _ in })

        let notes = try openNotes(in: wc)

        XCTAssertEqual(notes.titleForTesting, "ZenTerm 9.9.9")
        XCTAssertEqual(descendants(of: notes).filter { $0 is BulletLabel }.count, 1, "each note hangs at its text")
        XCTAssertNil(other.updateNotes, "the page opens only where it was asked for")
        XCTAssertNotNil(dim(in: wc), "the page dims the window")
    }

    func test_update_sendsOneInstall_andClosesThePage() throws {
        let wc = makeWindow()
        let replies = Replies()
        appUpdate.found(release, stage: .notDownloaded, reply: replies.reply)
        let notes = try openNotes(in: wc)

        notes.primaryButtonForTesting.performClick(nil)

        XCTAssertEqual(replies.choices, [.install])
        XCTAssertNil(wc.updateNotes)
        XCTAssertNil(dim(in: wc), "the dim leaves with the page")
    }

    func test_later_sendsDismiss_andPutsThePageAndTheCardAway() throws {
        let wc = makeWindow()
        let replies = Replies()
        appUpdate.found(release, stage: .notDownloaded, reply: replies.reply)
        let notes = try openNotes(in: wc)

        notes.laterButtonForTesting.performClick(nil)

        XCTAssertEqual(replies.choices, [.dismiss])
        XCTAssertNil(wc.updateNotes)
        XCTAssertNil(wc.updateCard)
    }

    func test_skip_sendsSkip() throws {
        let wc = makeWindow()
        let replies = Replies()
        appUpdate.found(release, stage: .notDownloaded, reply: replies.reply)
        let notes = try openNotes(in: wc)

        notes.skipButtonForTesting.performClick(nil)

        XCTAssertEqual(replies.choices, [.skip])
        XCTAssertNil(wc.updateNotes)
    }

    func test_theCloseButton_closesThePage_withoutAnswering() throws {
        let wc = makeWindow()
        let replies = Replies()
        appUpdate.found(release, stage: .notDownloaded, reply: replies.reply)
        let notes = try openNotes(in: wc)

        try click(notes.closeButtonForTesting)

        XCTAssertEqual(replies.choices, [])
        XCTAssertNil(wc.updateNotes)
        XCTAssertNotNil(wc.updateCard, "closing the page leaves the card")
    }
}
