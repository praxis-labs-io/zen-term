import AppKit
import Sparkle
import TerminalKit
import XCTest

@testable import ZenTerm

@MainActor
final class UpdateNotesInteractionTests: WindowTestCase {
    private final class Replies: @unchecked Sendable {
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

    private func openNotes(in wc: WindowController) throws -> UpdateNotesOverlay {
        let card = try XCTUnwrap(wc.sidebarColumn.updateCard)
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

    func test_fullNotes_opensThePageInThatWindow_overADim() throws {
        let wc = makeWindow()
        let other = makeWindow()
        appUpdate.found(release, stage: .notDownloaded, reply: { _ in })

        let notes = try openNotes(in: wc)

        XCTAssertEqual(notes.titleForTesting, "ZenTerm 9.9.9")
        XCTAssertEqual(descendants(of: notes).filter { $0 is BulletLabel }.count, 1, "each note hangs at its text")
        XCTAssertNil(other.updateNotes, "the page opens only where it was asked for")
        let dim = try XCTUnwrap(dim(in: wc), "the page dims the window")
        let siblings = try XCTUnwrap(dim.superview).subviews
        let dimIndex = try XCTUnwrap(siblings.firstIndex(of: dim))
        let pageIndex = try XCTUnwrap(siblings.firstIndex(of: notes))
        XCTAssertEqual(dimIndex, pageIndex - 1, "the dim sits right under the page, over everything else")
        XCTAssertEqual(dim.frame, try XCTUnwrap(dim.superview).bounds, "the dim covers the whole window")
    }

    func test_thePageTitle_followsTheCardTitle_whenTheUpdateIsReady() throws {
        let wc = makeWindow()
        appUpdate.found(release, stage: .notDownloaded, reply: { _ in })
        let notes = try openNotes(in: wc)

        appUpdate.found(release, stage: .downloaded, reply: { _ in })

        XCTAssertEqual(notes.titleForTesting, "9.9.9 Is Ready")
        XCTAssertEqual(notes.titleForTesting, wc.sidebarColumn.updateCard?.titleForTesting)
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
        XCTAssertNil(wc.sidebarColumn.updateCard)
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
        XCTAssertNotNil(wc.sidebarColumn.updateCard, "closing the page leaves the card")
    }

    func test_escape_closesThePage_withoutAnswering() throws {
        let wc = makeWindow()
        let replies = Replies()
        appUpdate.found(release, stage: .notDownloaded, reply: replies.reply)
        let notes = try openNotes(in: wc)
        let escape = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: wc.window.windowNumber, context: nil, characters: "\u{1b}",
                charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))

        XCTAssertTrue(notes.performKeyEquivalent(with: escape))

        XCTAssertEqual(replies.choices, [])
        XCTAssertNil(wc.updateNotes)
    }

    func test_anOfferWithNoBullets_opensThePageFromTheCard_withItsLinkAndSkip() throws {
        let wc = makeWindow()
        let replies = Replies()
        let bare = AppUpdate.Release(
            version: "9.9.9", notes: [], notesURL: URL(string: "https://example.com/notes"), isCritical: false)
        appUpdate.found(bare, stage: .notDownloaded, reply: replies.reply)
        let card = try XCTUnwrap(wc.sidebarColumn.updateCard)

        try XCTUnwrap(button("Full Notes", in: card), "no way to the page without bullets").performClick(nil)

        let notes = try XCTUnwrap(wc.updateNotes)
        XCTAssertTrue(descendants(of: notes).compactMap { $0 as? SectionCaption }.isEmpty, "no empty Changes list")
        XCTAssertNotNil(button("View on GitHub", in: notes))
        XCTAssertFalse(notes.skipButtonForTesting.isHidden)
        notes.skipButtonForTesting.performClick(nil)
        XCTAssertEqual(replies.choices, [.skip])
    }

    func test_thePagesText_linkAndSkip_startOnTheTitlesColumn() throws {
        let wc = makeWindow()
        appUpdate.found(release, stage: .notDownloaded, reply: { _ in })
        let notes = try openNotes(in: wc)
        notes.layoutSubtreeIfNeeded()
        let fields = descendants(of: notes).compactMap { $0 as? NSTextField }
        let title = try XCTUnwrap(fields.first { $0.stringValue == "ZenTerm 9.9.9" })
        let starts: [(String, NSView)] = [
            ("caption", try XCTUnwrap(descendants(of: notes).first { $0 is SectionCaption })),
            ("bullet", try XCTUnwrap(descendants(of: notes).first { $0 is BulletLabel })),
            ("View on GitHub", try XCTUnwrap(button("View on GitHub", in: notes))),
            ("Skip This Version", notes.skipButtonForTesting),
        ]

        for (name, view) in starts {
            XCTAssertEqual(textStart(of: view), textStart(of: title), accuracy: 0.5, name)
        }
    }

    private func textStart(of view: NSView) -> CGFloat {
        if let button = view as? AppButton {
            let inset = (button.bounds.width - button.attributedTitle.size().width) / 2
            return button.convert(NSPoint(x: inset, y: 0), to: nil).x
        }
        return view.convert(NSPoint(x: view.alignmentRectInsets.left, y: 0), to: nil).x
    }

    func test_aFinishedDownload_hidesSkip() throws {
        let wc = makeWindow()
        appUpdate.found(release, stage: .notDownloaded, reply: { _ in })
        let notes = try openNotes(in: wc)
        XCTAssertFalse(notes.skipButtonForTesting.isHidden, "premise: an offer can be skipped")

        appUpdate.downloading(fraction: 1)
        appUpdate.ready(reply: { _ in })

        XCTAssertEqual(notes.primaryButtonForTesting.attributedTitle.string, "Relaunch")
        XCTAssertTrue(notes.skipButtonForTesting.isHidden)
    }

    func test_aCriticalUpdate_hasNoSkip() throws {
        let wc = makeWindow()
        let critical = AppUpdate.Release(version: "9.9.9", notes: ["Fix"], notesURL: nil, isCritical: true)
        appUpdate.found(critical, stage: .notDownloaded, reply: { _ in })

        let notes = try openNotes(in: wc)

        XCTAssertTrue(notes.skipButtonForTesting.isHidden)
    }

    func test_aPageInAnotherWindow_followsTheDownload_andLeavesWhenTheOfferEnds() throws {
        let wc = makeWindow()
        let other = makeWindow()
        appUpdate.found(release, stage: .notDownloaded, reply: { _ in })
        let notes = try openNotes(in: other)

        try XCTUnwrap(button("Update", in: try XCTUnwrap(wc.sidebarColumn.updateCard))).performClick(nil)
        appUpdate.downloading(fraction: 0.3)

        XCTAssertEqual(notes.primaryButtonForTesting.attributedTitle.string, "Downloading\u{2026}")
        XCTAssertFalse(notes.primaryButtonForTesting.isEnabled)
        XCTAssertFalse(notes.skipButtonForTesting.isEnabled)

        let ready = Replies()
        appUpdate.ready(reply: ready.reply)
        XCTAssertEqual(notes.primaryButtonForTesting.attributedTitle.string, "Relaunch")
        notes.primaryButtonForTesting.performClick(nil)
        XCTAssertEqual(ready.choices, [.install])

        appUpdate.installed()
        XCTAssertNil(other.updateNotes, "no offer, no page")
    }
}
