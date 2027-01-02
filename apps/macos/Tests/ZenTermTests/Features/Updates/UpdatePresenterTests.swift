import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm
@testable import ZenTermAppTestSupport

@Suite(.leakChecked, ReducedMotion())
@MainActor
final class UpdatePresenterTests {
    private let release = AppUpdate.Release(
        version: "9.9.9", notes: ["Find keeps its place"], notesURL: ReleaseFeed.notesURL(version: "9.9.9"),
        isCritical: false)
    private let appUpdate = AppUpdate()
    private let flow: UpdateFlow
    private let first = RecordingUpdateDisplay()
    private let second = RecordingUpdateDisplay()
    private var opened: [URL] = []
    // Each window holds its presenter, which nothing else does.
    private var held: [UpdatePresenter] = []

    init() { flow = UpdateFlow(appUpdate: appUpdate) }

    @discardableResult
    private func present(on display: RecordingUpdateDisplay, flow: UpdateFlow? = nil) -> UpdatePresenter {
        let presenter = UpdatePresenter(
            flow: flow ?? self.flow, display: display, openLink: { [unowned self] in opened.append($0) })
        held.append(presenter)
        return presenter
    }

    @discardableResult
    private func presentBoth() -> [UpdatePresenter] { [present(on: first), present(on: second)] }

    private func offer(_ replies: RecordedReplies = RecordedReplies()) {
        appUpdate.found(release, stage: .notDownloaded, reply: replies.reply)
    }

    @Test func anOffer_reachesEveryWindow_andLeavesThemTogether() {
        presentBoth()

        offer()
        for display in [first, second] { #expect(display.entry?.title == "ZenTerm 9.9.9 Available") }

        appUpdate.installed()
        for display in [first, second] { #expect(display.entry == nil) }
    }

    @Test func aWindowOpenedLater_showsTheStandingOffer() {
        offer()
        present(on: first)

        #expect(first.entry?.title == "ZenTerm 9.9.9 Available")
    }

    @Test func theResultOfACheck_isNoEntryPoint() {
        let presenter = present(on: first)

        _ = appUpdate.notFound(userInitiated: true)
        #expect(first.entry == nil, "up to date is a toast")
        _ = appUpdate.failed(userInitiated: true)
        #expect(first.entry == nil, "couldn't check is a toast")
        presenter.openDialog()
        #expect(first.updateDialog == nil)
    }

    @Test func theDialog_hidesOnlyItsOwnWindowsEntryPoint_untilItCloses() {
        let presenters = presentBoth()
        offer()

        presenters[1].openDialog()
        #expect(second.updateDialog != nil)
        #expect(second.entry == nil)
        #expect(first.entry != nil, "the other window keeps its own")
        #expect(first.updateDialog == nil)
        #expect(flow.isDialogVisible)

        second.updateDialog?.dismiss()
        #expect(second.updateDialog == nil)
        #expect(second.entry == first.entry)
        #expect(!flow.isDialogVisible)
    }

    @Test func progress_neverBringsTheEntryPointBackUnderTheDialog() {
        let presenter = present(on: first)
        offer()
        presenter.openDialog()
        let shown = first.entries.count

        appUpdate.downloading(fraction: 0.3)
        appUpdate.preparing(fraction: nil)

        #expect(first.entries.dropFirst(shown).allSatisfy { $0 == nil })
    }

    @Test func aWindowThatCannotShowTheDialog_keepsItsEntryPoint() {
        first.refusesDialogs = true
        let presenter = present(on: first)
        offer()

        presenter.openDialog()

        #expect(first.updateDialog == nil)
        #expect(first.entry != nil)
    }

    @Test func aWindowThatClosesTheDialogItself_getsItsEntryPointBack() {
        let presenter = present(on: first)
        offer()
        presenter.openDialog()

        first.closeUpdateDialog()

        #expect(first.entry != nil)
    }

    @Test func everyWayOut_leavesTheReplyUnanswered() throws {
        let replies = RecordedReplies()
        let presenter = present(on: first)
        offer(replies)
        let escape = try TypedKey.escape.event()
        let exits: [(UpdateDialog) -> Void] = [
            { $0.perform(.later) }, { $0.dismiss() }, { _ = $0.performKeyEquivalent(with: escape) },
        ]

        for leave in exits {
            presenter.openDialog()
            leave(try #require(first.updateDialog))
            #expect(first.updateDialog == nil)
            #expect(first.entry != nil)
            #expect(appUpdate.status == .available(release))
        }

        #expect(replies.choices.isEmpty)
        appUpdate.install()
        #expect(replies.choices == [.install], "the reply is still live")
    }

    @Test func update_keepsTheDialogUp_andBothWindowsFollowTheWork() throws {
        let presenters = presentBoth()
        offer()
        for presenter in presenters { presenter.openDialog() }
        let dialogs = [try #require(first.updateDialog), try #require(second.updateDialog)]

        dialogs[0].perform(.update)
        appUpdate.downloading(fraction: 0.3)
        #expect(first.updateDialog === dialogs[0])
        for dialog in dialogs {
            #expect(dialog.content == UpdateDialogContent(.downloading(release, fraction: 0.3)))
        }

        appUpdate.preparing(fraction: nil)
        for dialog in dialogs { #expect(dialog.content == UpdateDialogContent(.preparing(release, fraction: nil))) }

        appUpdate.ready(reply: { _ in })
        for dialog in dialogs { #expect(dialog.content.actions == [.later, .relaunch]) }
    }

    @Test func aSecondWindowsAnswer_findsNothingToSpend() throws {
        let presenters = presentBoth()
        let offered = RecordedReplies()
        offer(offered)
        for presenter in presenters { presenter.openDialog() }
        let dialogs = [try #require(first.updateDialog), try #require(second.updateDialog)]

        for dialog in dialogs { dialog.perform(.update) }
        #expect(offered.choices == [.install])

        let ready = RecordedReplies()
        appUpdate.ready(reply: ready.reply)
        for dialog in dialogs { dialog.perform(.relaunch) }
        #expect(ready.choices == [.install])
    }

    @Test func closingAndReopeningDuringTheWork_findsItWhereItIs() {
        let presenter = present(on: first)
        let replies = RecordedReplies()
        offer(replies)
        presenter.openDialog()
        first.updateDialog?.perform(.update)
        first.updateDialog?.dismiss()

        appUpdate.downloading(fraction: 0.6)
        presenter.openDialog()

        #expect(first.updateDialog?.content == UpdateDialogContent(.downloading(release, fraction: 0.6)))
        #expect(replies.choices == [.install])
    }

    @Test func skip_answersOnce_andClearsEveryWindow() {
        let presenters = presentBoth()
        let replies = RecordedReplies()
        offer(replies)
        for presenter in presenters { presenter.openDialog() }

        first.updateDialog?.perform(.skip)

        #expect(replies.choices == [.skip])
        for display in [first, second] {
            #expect(display.updateDialog == nil)
            #expect(display.entry == nil)
        }
    }

    @Test func relaunch_closesTheDialog_andARefusedQuitCanBeRetried() {
        let presenter = present(on: first)
        offer()
        let ready = RecordedReplies()
        appUpdate.ready(reply: ready.reply)
        presenter.openDialog()

        first.updateDialog?.perform(.relaunch)
        #expect(ready.choices == [.install])
        #expect(first.updateDialog == nil)

        var retries = 0
        appUpdate.installing { retries += 1 }
        #expect(first.entry != nil, "the ready offer stands")
        for expected in 1...2 {
            presenter.openDialog()
            first.updateDialog?.perform(.relaunch)
            #expect(retries == expected)
        }
        #expect(ready.choices == [.install])
    }

    @Test func anActionTheDialogNoLongerOffers_isIgnored() {
        let presenter = present(on: first)
        let ready = RecordedReplies()
        offer()
        appUpdate.ready(reply: ready.reply)
        presenter.openDialog()

        first.updateDialog?.perform(.update)
        first.updateDialog?.perform(.skip)

        #expect(ready.choices.isEmpty)
        #expect(first.updateDialog != nil)
    }

    @Test func theReleaseNotesLink_opensTheOfferedVersion() {
        let presenter = present(on: first)
        offer()
        presenter.openDialog()
        first.updateDialog?.openReleaseNotes()

        let newer = AppUpdate.Release(
            version: "9.9.10", notes: ["One fix"], notesURL: ReleaseFeed.notesURL(version: "9.9.10"),
            isCritical: false)
        appUpdate.found(newer, stage: .notDownloaded, reply: { _ in })
        first.updateDialog?.openReleaseNotes()

        #expect(
            opened.map(\.absoluteString) == [
                "https://zenterm.io/releases#v9.9.9", "https://zenterm.io/releases#v9.9.10",
            ])
    }

    @Test func theSimulatorsReady_isAnAlreadyDownloadedOffer_andClearRemovesIt() {
        let simulator = UpdateSimulator(clock: ManualClock()) { _ in }
        let presenter = present(on: first, flow: simulator.flow)

        simulator.run(.ready)
        presenter.openDialog()
        #expect(first.updateDialog?.content.actions == [.later, .relaunch])

        simulator.run(.clear)
        #expect(simulator.appUpdate.status == nil)
        #expect(first.updateDialog == nil)
        #expect(first.entry == nil)
    }
}
