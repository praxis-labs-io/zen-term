import AppKit
import Sparkle
import Testing
import ZenTermTestSupport
import os

@testable import ZenTerm
@testable import ZenTermAppTestSupport

@Suite(.leakChecked)
@MainActor
struct UpdatePresenterTests {
    private final class Display: UpdateDisplay {
        private(set) var updateCard: UpdateCardView?
        private(set) var collapsedStatus: UpdateCardView.State?
        private(set) var updateNotes: UpdateNotesOverlay?

        func showUpdateCard(_ card: UpdateCardView?) { updateCard = card }
        func showCollapsedUpdateStatus(_ state: UpdateCardView.State?) { collapsedStatus = state }

        func presentUpdateNotes(_ overlay: UpdateNotesOverlay) {
            guard updateNotes == nil else { return }
            updateNotes = overlay
        }

        func closeUpdateNotes() { updateNotes = nil }
    }

    private final class Replies: Sendable {
        private let seen = OSAllocatedUnfairLock<[SPUUserUpdateChoice]>(initialState: [])
        var choices: [SPUUserUpdateChoice] { seen.withLock { $0 } }
        var reply: AppUpdate.Reply { { [seen] choice in seen.withLock { $0.append(choice) } } }
    }

    private let release = AppUpdate.Release(
        version: "9.9.9", notes: ["Find keeps its place"], notesURL: nil, isCritical: false)
    private let appUpdate = AppUpdate()
    private let flow: UpdateFlow

    init() { flow = UpdateFlow(appUpdate: appUpdate) }

    private func present(on display: Display, flow: UpdateFlow? = nil) -> UpdatePresenter {
        UpdatePresenter(flow: flow ?? self.flow, display: display, openLink: { _ in })
    }

    @Test func anOffer_showsTheCardOnEveryDisplay_andTheCardLeavesWithIt() {
        let first = Display()
        let second = Display()
        let presenters = [present(on: first), present(on: second)]
        defer { withExtendedLifetime(presenters) {} }

        appUpdate.found(release, stage: .notDownloaded, reply: { _ in })

        for display in [first, second] {
            #expect(display.updateCard?.titleForTesting == "ZenTerm 9.9.9")
            #expect(display.collapsedStatus == .offer(release))
        }

        appUpdate.installed()

        for display in [first, second] {
            #expect(display.updateCard == nil)
            #expect(display.collapsedStatus == nil)
        }
    }

    @Test func aDisplayPresentedLater_showsTheStandingOffer() {
        appUpdate.found(release, stage: .notDownloaded, reply: { _ in })
        let display = Display()

        let presenter = present(on: display)
        defer { withExtendedLifetime(presenter) {} }

        #expect(display.updateCard?.titleForTesting == "ZenTerm 9.9.9")
        #expect(display.collapsedStatus == .offer(release))
    }

    @Test func upToDateAndCouldNotCheck_showNoCard() {
        let display = Display()
        let presenter = present(on: display)
        defer { withExtendedLifetime(presenter) {} }

        _ = appUpdate.notFound(userInitiated: true)
        #expect(display.updateCard == nil, "up to date is a toast")
        _ = appUpdate.failed(userInitiated: true)
        #expect(display.updateCard == nil, "couldn't check is a toast")
    }

    @Test func aChange_updatesTheCardInPlace() throws {
        let display = Display()
        let presenter = present(on: display)
        defer { withExtendedLifetime(presenter) {} }
        appUpdate.found(release, stage: .notDownloaded, reply: { _ in })
        let card = try #require(display.updateCard)

        appUpdate.downloading(fraction: 0.3)

        #expect(display.updateCard === card, "a new card would reset the open notes and the focus")
        #expect(card.state == .downloading(release, fraction: 0.3))
    }

    @Test func theNotesPage_followsTheDownload_andLeavesWhenTheOfferEnds() throws {
        let display = Display()
        let presenter = present(on: display)
        defer { withExtendedLifetime(presenter) {} }
        appUpdate.found(release, stage: .notDownloaded, reply: { _ in })
        presenter.openNotes()
        let notes = try #require(display.updateNotes)

        flow.install()
        appUpdate.downloading(fraction: 0.3)

        #expect(notes.primaryButtonForTesting.attributedTitle.string == "Downloading\u{2026}")
        #expect(!notes.primaryButtonForTesting.isEnabled)
        #expect(!notes.skipButtonForTesting.isEnabled)

        let ready = Replies()
        appUpdate.ready(reply: ready.reply)
        #expect(notes.primaryButtonForTesting.attributedTitle.string == "Relaunch")
        notes.primaryButtonForTesting.performClick(nil)
        #expect(ready.choices == [.install])

        appUpdate.installed()
        #expect(display.updateNotes == nil, "no offer, no page")
    }

    @Test func closingAndReopeningDuringTheWork_findsItWhereItIs() throws {
        let display = Display()
        let presenter = present(on: display)
        defer { withExtendedLifetime(presenter) {} }
        let replies = Replies()
        appUpdate.found(release, stage: .notDownloaded, reply: replies.reply)
        flow.install()
        presenter.openNotes()
        appUpdate.downloading(fraction: 0.3)

        display.closeUpdateNotes()
        appUpdate.downloading(fraction: 0.6)
        presenter.openNotes()
        #expect(display.updateNotes?.state == .downloading(release, fraction: 0.6))

        display.closeUpdateNotes()
        appUpdate.preparing(fraction: nil)
        presenter.openNotes()
        #expect(display.updateNotes?.state == .preparing(release, fraction: nil))
        #expect(replies.choices == [.install])
    }

    @Test func aDialogInAnyWindow_isVisibleToTheFlow() {
        let first = Display()
        let second = Display()
        let presenters = [present(on: first), present(on: second)]
        defer { withExtendedLifetime(presenters) {} }
        appUpdate.found(release, stage: .notDownloaded, reply: { _ in })
        #expect(!flow.isDialogVisible)

        presenters[1].openNotes()
        #expect(flow.isDialogVisible)

        second.closeUpdateNotes()
        #expect(!flow.isDialogVisible)
    }

    @Test func openingNotesWithNoOffer_showsNothing() {
        let display = Display()
        let presenter = present(on: display)
        defer { withExtendedLifetime(presenter) {} }

        presenter.openNotes()

        #expect(display.updateNotes == nil)
    }

    @Test func theSimulatorsReady_isAnAlreadyDownloadedOffer_andClearRemovesTheCard() {
        let simulator = UpdateSimulator(clock: ManualClock()) { _ in }
        let display = Display()
        let presenter = present(on: display, flow: simulator.flow)
        defer { withExtendedLifetime(presenter) {} }

        simulator.run(.ready)
        #expect(display.updateCard?.titleForTesting == "9.9.9 Is Ready")

        simulator.run(.clear)
        #expect(simulator.appUpdate.status == nil)
        #expect(display.updateCard == nil)
    }
}
