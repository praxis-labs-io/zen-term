import AppKit
import Sparkle
import TerminalKit
import XCTest

@testable import ZenTerm

@MainActor
final class UpdateCardInteractionTests: WindowTestCase {
    private final class Replies: @unchecked Sendable {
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
    private var checks = 0

    override func setUp() {
        super.setUp()
        originalOverride = TerminalSurfaceFactory.makeOverride
        TerminalSurfaceFactory.makeOverride = { RecordingSurface() }
        Motion.isReduceMotionEnabled = { true }
        appUpdate = AppUpdate()
        flow = UpdateFlow(appUpdate: appUpdate) { [unowned self] in checks += 1 }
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

    func test_theCard_fillsTheSidebarSlotWidth() throws {
        let wc = makeWindow()

        appUpdate.found(release, stage: .notDownloaded, reply: { _ in })
        wc.window.contentView?.layoutSubtreeIfNeeded()

        let card = try card(in: wc)
        let slot = try XCTUnwrap(card.superview)
        XCTAssertGreaterThan(slot.bounds.width, 0, "premise: the slot is laid out")
        XCTAssertEqual(card.frame.minX, 0, accuracy: 0.5)
        XCTAssertEqual(card.frame.width, slot.bounds.width, accuracy: 0.5)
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
        XCTAssertEqual(checks, 0, "a second click inside the session is not a new check")
    }

    func test_later_sendsDismiss_andKeepsTheCard() throws {
        let wc = makeWindow()
        let replies = Replies()
        appUpdate.found(release, stage: .notDownloaded, reply: replies.reply)

        try XCTUnwrap(button("Later", in: try card(in: wc))).performClick(nil)
        appUpdate.sessionEnded()

        XCTAssertEqual(replies.choices, [.dismiss])
        XCTAssertEqual(try card(in: wc).titleForTesting, "ZenTerm 9.9.9", "Later keeps the card")
    }

    func test_updateAfterLater_readsChecking_inEveryWindow() throws {
        let wc = makeWindow()
        let other = makeWindow()
        appUpdate.found(release, stage: .notDownloaded, reply: { _ in })
        flow.later()
        appUpdate.sessionEnded()

        try XCTUnwrap(button("Update", in: try card(in: wc))).performClick(nil)

        XCTAssertEqual(checks, 1)
        XCTAssertTrue(texts(in: try card(in: wc)).contains("Checking\u{2026}"))
        XCTAssertTrue(texts(in: try card(in: other)).contains("Checking\u{2026}"))
        XCTAssertNil(button("Update", in: try card(in: wc)), "nothing to click while Sparkle looks")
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
        XCTAssertEqual(card.glyphTintForTesting, Theme.current.chrome.accent.nsColor)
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

    func test_aCriticalOffer_leadsWithTheWarningGlyph() throws {
        let wc = makeWindow()
        let critical = AppUpdate.Release(version: "9.9.9", notes: [], notesURL: nil, isCritical: true)

        appUpdate.found(critical, stage: .notDownloaded, reply: { _ in })

        let card = try card(in: wc)
        XCTAssertEqual(card.glyphTintForTesting, Theme.current.chrome.warning.nsColor)
        XCTAssertTrue(texts(in: card).contains("Security update \u{00B7}"))
        XCTAssertNotNil(button("Full Notes", in: card), "a critical offer with no bullets still reaches its notes")
    }

    func test_theSecurityLead_sharesTheChangeCountsBaseline() throws {
        let wc = makeWindow()
        let critical = AppUpdate.Release(
            version: "9.9.9", notes: ["Fix", "Fix again"], notesURL: nil, isCritical: true)
        appUpdate.found(critical, stage: .notDownloaded, reply: { _ in })
        wc.window.contentView?.layoutSubtreeIfNeeded()
        let card = try card(in: wc)
        let lead = try XCTUnwrap(
            descendants(of: card).compactMap { $0 as? NSTextField }.first {
                $0.stringValue.hasPrefix("Security update")
            })
        let changes = try XCTUnwrap(button("2 Changes", in: card))

        XCTAssertEqual(drawnBaseline(of: lead), drawnBaseline(of: changes), accuracy: 0.5)
    }

    private func drawnBaseline(of label: NSTextField) -> CGFloat {
        let top = label.convert(NSPoint(x: 0, y: label.isFlipped ? 0 : label.bounds.maxY), to: nil).y
        return top - label.firstBaselineOffsetFromTop
    }

    private func drawnBaseline(of button: AppButton) -> CGFloat {
        let title = button.attributedTitle
        let font = title.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        let size = title.size()
        let top = button.convert(NSPoint(x: 0, y: button.isFlipped ? 0 : button.bounds.maxY), to: nil).y
        let textTop = (button.bounds.height - size.height) / 2
        return top - textTop - (font?.ascender ?? 0)
    }

    func test_everyStatesLines_startUnderTheIcon() throws {
        let wc = makeWindow()
        let critical = AppUpdate.Release(version: "9.9.9", notes: [], notesURL: nil, isCritical: true)
        let cases: [(String, () -> Void, [String])] = [
            ("offer", { self.appUpdate.found(self.release, stage: .notDownloaded, reply: { _ in }) }, ["2 Changes"]),
            (
                "security", { self.appUpdate.found(critical, stage: .notDownloaded, reply: { _ in }) },
                ["Security update"]
            ),
            ("downloading", { self.appUpdate.downloading(fraction: 0.4) }, ["Downloading"]),
            ("ready", { self.appUpdate.ready(reply: { _ in }) }, ["Relaunch ZenTerm"]),
        ]
        for (name, enter, texts) in cases {
            enter()
            let card = try card(in: wc)
            wc.window.contentView?.layoutSubtreeIfNeeded()
            let edge = try iconEdge(in: card)
            XCTAssertGreaterThan(try titleStart(in: card), edge + 1, "\(name): premise: the title sits past the icon")
            for text in texts {
                let view = try XCTUnwrap(textView(text, in: card), "\(name): no \(text)")
                XCTAssertEqual(textStart(of: view), edge, accuracy: 0.5, "\(name): \(text)")
            }
            if name == "downloading" {
                XCTAssertEqual(textStart(of: card.progressBarForTesting), edge, accuracy: 0.5, "the bar")
            }
        }
    }

    func test_expanding_replacesTheChangeLine_withNotesUnderTheIcon() throws {
        let wc = makeWindow()
        appUpdate.found(release, stage: .notDownloaded, reply: { _ in })
        let card = try card(in: wc)
        try XCTUnwrap(button("2 Changes", in: card)).performClick(nil)
        wc.window.contentView?.layoutSubtreeIfNeeded()
        let edge = try iconEdge(in: card)

        XCTAssertNil(button("2 Changes", in: card), "the change line gives way to the notes")
        XCTAssertFalse(descendants(of: card).contains { $0 is Divider }, "no rule over the notes")
        let bullets = descendants(of: card).filter { $0 is BulletLabel }
        XCTAssertEqual(bullets.count, 2)
        for view in bullets + [try XCTUnwrap(button("Full Notes", in: card))] {
            XCTAssertEqual(textStart(of: view), edge, accuracy: 0.5)
        }
    }

    func test_aRealClickOnTheChangeCount_expandsTheCard_withoutOpeningTheNotesPage() throws {
        let wc = makeWindow()
        appUpdate.found(release, stage: .notDownloaded, reply: { _ in })
        wc.window.contentView?.layoutSubtreeIfNeeded()
        wc.window.orderFrontRegardless()
        defer { wc.window.orderOut(nil) }
        let changes = try XCTUnwrap(button("2 Changes", in: try card(in: wc)))
        let point = changes.convert(NSPoint(x: changes.bounds.midX, y: changes.bounds.midY), to: nil)
        func mouse(_ type: NSEvent.EventType) throws -> NSEvent {
            try XCTUnwrap(
                NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: wc.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }

        NSApp.postEvent(try mouse(.leftMouseUp), atStart: false)
        wc.window.sendEvent(try mouse(.leftMouseDown))
        let leftover = NSApp.nextEvent(matching: .leftMouseUp, until: .distantPast, inMode: .default, dequeue: true)
        if let leftover { wc.window.sendEvent(leftover) }

        XCTAssertEqual(descendants(of: try card(in: wc)).filter { $0 is BulletLabel }.count, 2, "the card expands")
        XCTAssertNil(wc.updateNotes, "the click only expands the card")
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

    func test_checking_startsUnderTheIcon() throws {
        let wc = makeWindow()
        appUpdate.found(release, stage: .notDownloaded, reply: { _ in })
        flow.later()
        appUpdate.sessionEnded()
        try XCTUnwrap(button("Update", in: try card(in: wc))).performClick(nil)
        wc.window.contentView?.layoutSubtreeIfNeeded()
        let card = try card(in: wc)

        let checking = try XCTUnwrap(textView("Checking", in: card))
        XCTAssertEqual(textStart(of: checking), try iconEdge(in: card), accuracy: 0.5)
    }

    private func iconEdge(in card: UpdateCardView) throws -> CGFloat {
        let column = try XCTUnwrap(card.subviews.first { $0 is NSStackView } as? NSStackView)
        let header = try XCTUnwrap(column.arrangedSubviews.first as? NSStackView)
        let slot = try XCTUnwrap(header.arrangedSubviews.first)
        return slot.convert(NSPoint.zero, to: nil).x
    }

    private func titleStart(in card: UpdateCardView) throws -> CGFloat {
        textStart(of: try XCTUnwrap(textView(card.titleForTesting, in: card)))
    }

    private func textView(_ prefix: String, in view: NSView) -> NSView? {
        descendants(of: view).first {
            if let button = $0 as? AppButton { return button.attributedTitle.string.hasPrefix(prefix) }
            return ($0 as? NSTextField)?.stringValue.hasPrefix(prefix) == true
        }
    }

    private func textStart(of view: NSView) -> CGFloat {
        if let button = view as? AppButton {
            let inset = (button.bounds.width - button.attributedTitle.size().width) / 2
            return button.convert(NSPoint(x: inset, y: 0), to: nil).x
        }
        let insets = view.alignmentRectInsets
        return view.convert(NSPoint(x: insets.left, y: 0), to: nil).x
    }

    func test_relaunchOnAHeldReadyUpdate_readsChecking() throws {
        let wc = makeWindow()
        appUpdate.found(release, stage: .downloaded, reply: { _ in })
        flow.later()
        appUpdate.sessionEnded()

        try XCTUnwrap(button("Relaunch", in: try card(in: wc))).performClick(nil)

        XCTAssertEqual(checks, 1)
        XCTAssertTrue(texts(in: try card(in: wc)).contains("Checking\u{2026}"))
        XCTAssertNil(button("Relaunch", in: try card(in: wc)), "no second press while Sparkle looks")
    }
}
