import AppKit
import Sparkle
import Testing
import ZenTermTestSupport
import os

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
final class UpdateCardTests {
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
        version: "9.9.9", notes: ["Find keeps its place", "Floats reopen at size"],
        notesURL: URL(string: "https://example.com/notes"), isCritical: false)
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

    private func texts(in view: NSView) -> [String] {
        descendants(of: view).compactMap { ($0 as? NSTextField)?.stringValue }
    }

    private func card() throws -> UpdateCardView {
        try #require(display.updateCard, "no update card")
    }

    @Test func aClickInASecondWindow_neverAnswersTwice() throws {
        let other = Display()
        let otherPresenter = UpdatePresenter(
            flow: UpdateFlow(appUpdate: appUpdate), display: other, openLink: { _ in })
        defer { withExtendedLifetime(otherPresenter) {} }
        let offer = Replies()
        let ready = Replies()

        appUpdate.found(release, stage: .notDownloaded, reply: offer.reply)
        let updates = [try #require(button("Update", in: try card())), try #require(otherButton("Update", on: other))]
        for update in updates { update.performClick(nil) }
        #expect(offer.choices == [.install])

        appUpdate.ready(reply: ready.reply)
        let relaunches = [
            try #require(button("Relaunch", in: try card())), try #require(otherButton("Relaunch", on: other)),
        ]
        for relaunch in relaunches { relaunch.performClick(nil) }
        #expect(ready.choices == [.install])
    }

    private func otherButton(_ title: String, on display: Display) -> AppButton? {
        display.updateCard.flatMap { button(title, in: $0) }
    }

    @Test func downloading_givesTheButtonsWayToProgress() throws {
        appUpdate.found(release, stage: .notDownloaded, reply: { _ in })

        appUpdate.downloading(fraction: 0.45)

        let card = try card()
        #expect(button("Update", in: card) == nil)
        #expect(texts(in: card).contains("45%"))
        #expect(card.progressBarForTesting.superview != nil)
    }

    @Test func aDownloadWithNoRelease_namesTheDownload_notTheInstalledVersion() throws {
        appUpdate.downloading(fraction: 0.2)

        #expect(try card().titleForTesting == "Downloading Update")
    }

    @Test func aNewRelease_collapsesTheNotes_andBringsTheChangeLineBack() throws {
        appUpdate.found(release, stage: .notDownloaded, reply: { _ in })
        try #require(button("2 Changes", in: try card())).performClick(nil)
        #expect(button("2 Changes", in: try card()) == nil, "premise: expanded")

        let newer = AppUpdate.Release(version: "9.9.10", notes: ["One fix"], notesURL: nil, isCritical: false)
        appUpdate.found(newer, stage: .notDownloaded, reply: { _ in })

        #expect(button("1 Change", in: try card()) != nil)
        #expect(descendants(of: try card()).filter { $0 is BulletLabel }.isEmpty)
    }
}
