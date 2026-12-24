import AppKit
import Sparkle
import Testing
import ZenTermTestSupport
import os

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
final class UpdateNotesTests {
    private final class Display: UpdateDisplay {
        private(set) var updateCard: UpdateCardView?
        private(set) var updateNotes: UpdateNotesOverlay?

        func showUpdateCard(_ card: UpdateCardView?) { updateCard = card }
        func showCollapsedUpdateStatus(_ state: UpdateCardView.State?) {}
        func presentUpdateNotes(_ overlay: UpdateNotesOverlay) { updateNotes = overlay }
        func closeUpdateNotes() { updateNotes = nil }
    }

    private final class Replies: Sendable {
        private let seen = OSAllocatedUnfairLock<[SPUUserUpdateChoice]>(initialState: [])
        var choices: [SPUUserUpdateChoice] { seen.withLock { $0 } }
        var reply: AppUpdate.Reply { { [seen] choice in seen.withLock { $0.append(choice) } } }
    }

    private let release = AppUpdate.Release(
        version: "9.9.9", notes: ["Find keeps its place"], notesURL: URL(string: "https://example.com/notes"),
        isCritical: false)
    private let appUpdate = AppUpdate()
    private let display = Display()
    private let presenter: UpdatePresenter

    init() {
        presenter = UpdatePresenter(flow: UpdateFlow(appUpdate: appUpdate), display: display, openLink: { _ in })
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func button(_ title: String, in view: NSView) -> AppButton? {
        descendants(of: view).compactMap { $0 as? AppButton }.first {
            $0.attributedTitle.string.hasPrefix(title)
        }
    }

    private func openNotes() throws -> UpdateNotesOverlay {
        presenter.openNotes()
        return try #require(display.updateNotes, "no notes page")
    }

    @Test func thePageTitle_followsTheCardTitle_whenTheUpdateIsReady() throws {
        appUpdate.found(release, stage: .notDownloaded, reply: { _ in })
        let notes = try openNotes()

        appUpdate.found(release, stage: .downloaded, reply: { _ in })

        #expect(notes.titleForTesting == "9.9.9 Is Ready")
        #expect(notes.titleForTesting == display.updateCard?.titleForTesting)
    }

    @Test func escape_closesThePage_withoutAnswering() throws {
        let replies = Replies()
        appUpdate.found(release, stage: .notDownloaded, reply: replies.reply)
        let notes = try openNotes()

        #expect(notes.performKeyEquivalent(with: try TypedKey.escape.event()))

        #expect(replies.choices.isEmpty)
        #expect(display.updateNotes == nil)
    }

    @Test func later_closesThePage_andKeepsTheOffer() throws {
        let replies = Replies()
        appUpdate.found(release, stage: .notDownloaded, reply: replies.reply)

        try #require(button("Later", in: try openNotes())).performClick(nil)

        #expect(replies.choices.isEmpty)
        #expect(display.updateNotes == nil)
        #expect(display.updateCard?.state == .offer(release))
        appUpdate.install()
        #expect(replies.choices == [.install], "the reply is still live")
    }

    @Test func anOfferWithNoBullets_opensThePageFromTheCard_withItsLinkAndSkip() throws {
        let replies = Replies()
        let bare = AppUpdate.Release(
            version: "9.9.9", notes: [], notesURL: URL(string: "https://example.com/notes"), isCritical: false)
        appUpdate.found(bare, stage: .notDownloaded, reply: replies.reply)
        let card = try #require(display.updateCard)

        try #require(button("Full Notes", in: card), "no way to the page without bullets").performClick(nil)

        let notes = try #require(display.updateNotes)
        #expect(descendants(of: notes).compactMap { $0 as? SectionCaption }.isEmpty, "no empty Changes list")
        #expect(button("View Release Notes", in: notes) != nil)
        #expect(!notes.skipButtonForTesting.isHidden)
        notes.skipButtonForTesting.performClick(nil)
        #expect(replies.choices == [.skip])
    }

    @Test func aFinishedDownload_hidesSkip() throws {
        appUpdate.found(release, stage: .notDownloaded, reply: { _ in })
        let notes = try openNotes()
        #expect(!notes.skipButtonForTesting.isHidden, "premise: an offer can be skipped")

        appUpdate.downloading(fraction: 1)
        appUpdate.ready(reply: { _ in })

        #expect(notes.primaryButtonForTesting.attributedTitle.string == "Relaunch")
        #expect(notes.skipButtonForTesting.isHidden)
    }

    @Test func aCriticalUpdate_hasNoSkip() throws {
        let critical = AppUpdate.Release(version: "9.9.9", notes: ["Fix"], notesURL: nil, isCritical: true)
        appUpdate.found(critical, stage: .notDownloaded, reply: { _ in })

        #expect(try openNotes().skipButtonForTesting.isHidden)
    }

    @Test func loadBundledIcon_readsAndDecodesOffMain_andReturnsNilOutsideBundles() async throws {
        let nonBundle = await UpdateNotesOverlay.loadBundledIcon(in: URL(fileURLWithPath: "/usr/bin"))
        #expect(nonBundle == nil)

        let png = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
            )?.representation(using: .png, properties: [:]))
        let ranOnMain = OSAllocatedUnfairLock<Bool?>(initialState: nil)
        let readURL = OSAllocatedUnfairLock<URL?>(initialState: nil)
        let bundleURL = URL(fileURLWithPath: "/Applications/Test.app")

        let decoded = try #require(
            await UpdateNotesOverlay.loadBundledIcon(in: bundleURL) { url in
                ranOnMain.withLock { $0 = Thread.isMainThread }
                readURL.withLock { $0 = url }
                return png
            })
        #expect(ranOnMain.withLock { $0 } == false)
        #expect(readURL.withLock { $0 } == bundleURL.appendingPathComponent("Contents/Resources/AppIcon.icns"))
        #expect(decoded.width == 2)
    }
}
