import ControlProtocol
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class PaneDraftsTests {
    private let drafts = PaneDrafts()
    private let surface = SurfaceID(raw: 1)
    private let clock = ManualClock()
    private var delivered: [String] = []
    private var overDraft: [Bool] = []
    private var dropped: [String] = []
    private var blocked = false

    init() {
        drafts.clock = clock
    }

    private func message(_ name: String, setsDraftAside: @escaping () -> Bool = { false }) -> PaneDrafts.Message {
        PaneDrafts.Message(
            isTask: false, setsDraftAside: setsDraftAside, isBlocked: { [unowned self] in blocked },
            deliver: { [unowned self] in
                delivered.append(name)
                overDraft.append($0)
            },
            drop: { [unowned self] _ in dropped.append(name) })
    }

    private func queue(_ name: String, settingTheDraftAside: Bool = false) {
        drafts.queue(surface, message(name, setsDraftAside: { settingTheDraftAside }))
    }

    private func type(_ edits: DraftEdit...) {
        for edit in edits { drafts.typed(edit, into: surface) }
    }

    @Test func aMessageBehindADroppedOneIsJudgedOnItsOwn_soOneThatCannotSetTheDraftAsideWaits() {
        var blockedFirst = true
        type(.add("mine"))
        drafts.queue(
            surface,
            PaneDrafts.Message(
                isTask: false, setsDraftAside: { true }, isBlocked: { blockedFirst },
                deliver: { [unowned self] _ in delivered.append("submits") },
                drop: { [unowned self] _ in dropped.append("submits") }))
        queue("only pastes")

        clock.advance(by: PaneDrafts.draftWait)
        for _ in 0...Int(PaneDrafts.longestBlockedHold) {
            if dropped.isEmpty { clock.advance(by: PaneDrafts.blockedRecheck) } else { blockedFirst = false }
        }
        clock.advance(by: 3600)

        #expect(dropped == ["submits"])
        #expect(delivered.isEmpty)
    }

    @Test func anAgentThatCanSetTheDraftAsideOnlyLaterStillGetsTheMinute() {
        var canSetAside = false
        type(.add("mine"))
        drafts.queue(surface, message("go", setsDraftAside: { canSetAside }))
        canSetAside = true

        clock.advance(by: PaneDrafts.draftWait)

        #expect(delivered == ["go"])
        #expect(overDraft == [true])
    }

    @Test func aMessageThatCannotSetTheDraftAsideWaitsForThePersonsReturn_thenArrivesOnItsOwn() {
        type(.add("f"), .add("i"), .add("x"))
        queue("review x.swift")
        clock.advance(by: 3600)
        #expect(delivered == [], "the draft is unsent, however long it sits")

        type(.submit)
        #expect(delivered == [], "the person's Return reaches the pane before the message")
        clock.advance(by: 0)

        #expect(delivered == ["review x.swift"])
        #expect(overDraft == [false])
    }

    @Test func aKeyInTheDraftRestartsTheMinute() {
        type(.add("fix"))
        queue("go", settingTheDraftAside: true)

        clock.advance(by: PaneDrafts.draftWait - 1)
        type(.add(" it"))
        clock.advance(by: PaneDrafts.draftWait - 1)
        #expect(delivered == [], "the key started the minute over")
        clock.advance(by: 1)

        #expect(delivered == ["go"])
        #expect(overDraft == [true])
    }

    @Test func theDraftOutlivesADelivery_soTheNextMessageSetsItAsideToo_andItsReturnStillSendsIt() {
        type(.add("mine"))
        queue("first", settingTheDraftAside: true)
        queue("second", settingTheDraftAside: true)

        clock.advance(by: PaneDrafts.draftWait)
        #expect(delivered == ["first"], "one at a time over a draft")
        clock.advance(by: PaneDrafts.draftRestorePause)
        #expect(delivered == ["first", "second"])

        queue("third", settingTheDraftAside: true)
        clock.advance(by: PaneDrafts.draftRestorePause)
        #expect(delivered == ["first", "second", "third"])
        #expect(overDraft == [true, true, true], "the draft is back each time, so it is set aside again")

        type(.submit)
        clock.advance(by: 0)
        #expect(!drafts.isHolding(surface), "the person's Return sent their draft")
    }

    @Test func aMessageRightAfterADeliveryOverTheDraftWaitsForTheDraftToComeBack() {
        type(.add("mine"))
        queue("first", settingTheDraftAside: true)
        clock.advance(by: PaneDrafts.draftWait)
        #expect(delivered == ["first"])

        queue("second", settingTheDraftAside: true)
        #expect(delivered == ["first"], "Claude Code is still putting the draft back")
        clock.advance(by: PaneDrafts.draftRestorePause)

        #expect(delivered == ["first", "second"])
    }

    @Test func aMessageThatCannotSetTheDraftAsideNeverLandsInIt() {
        type(.add("mine"))
        queue("/clear")

        clock.advance(by: 3600)

        #expect(delivered == [])
    }

    @Test func onlyASubmittedMessageThatIsNoSlashCommandStartsATask() {
        #expect(ControlResponder.startsTask(ControlArgs(text: "review x.swift", enter: true)))
        #expect(ControlResponder.startsTask(ControlArgs(text: "/clear\nand more", enter: true)))
        #expect(!ControlResponder.startsTask(ControlArgs(text: "/clear", enter: true)))
        #expect(!ControlResponder.startsTask(ControlArgs(text: "partial")))
        #expect(!ControlResponder.startsTask(ControlArgs(text: "", enter: true)))
    }

    @Test func onlyClaudeCodeHasADraftStash() {
        #expect(AgentRules.draftStash(for: "claude-code") == Chord(control: true, key: "s"))
        #expect(AgentRules.draftStash(for: "aider") == nil)
    }

    @Test func thePersonsStashAtAnEmptyPromptBringsTextBack_soItIsADraft() {
        type(.stash)
        queue("partial")

        clock.advance(by: 3600)

        #expect(delivered == [])
    }

    @Test func heldMessagesArriveInOrder_andNothingHoldsOnceTheReturnSendsThem() {
        #expect(!drafts.isHolding(surface), "a pane with no draft takes a message at once")
        type(.add("a"))

        queue("second")
        type(.submit)
        #expect(drafts.isHolding(surface), "a message sent now goes behind the one held")
        queue("third")
        clock.advance(by: 0)

        #expect(delivered == ["second", "third"])
        #expect(!drafts.isHolding(surface))
    }

    @Test func aClearedDraftReleasesTheMessageAfterTheQuietPause() {
        type(.add("n"), .add("e"), .add("v"))
        queue("go")

        type(.clear)
        clock.advance(by: PaneDrafts.quiet - 0.5)
        #expect(delivered == [])
        clock.advance(by: 0.5)

        #expect(delivered == ["go"])
    }

    @Test func backspacingADraftAwayReleasesTheMessageAfterTheQuietPause() {
        type(.add("h"), .add("i"))
        queue("go")

        type(.removeOne)
        clock.advance(by: 3600)
        #expect(delivered == [], "one character is still unsent")
        type(.removeOne)
        clock.advance(by: PaneDrafts.quiet)

        #expect(delivered == ["go"])
    }

    @Test(arguments: [[DraftEdit.addUnknown], [.add("h"), .add("i"), .removeUnknown]])
    func backspaceNeverEndsADraftOfUnknownLength(start: [DraftEdit]) {
        for edit in start { type(edit) }
        queue("go")

        for _ in 0..<20 { type(.removeOne) }
        clock.advance(by: 3600)
        #expect(delivered == [], "\(start) left text ZenTerm could not count")
        type(.clear)
        clock.advance(by: PaneDrafts.quiet)

        #expect(delivered == ["go"])
    }

    @Test func recalledTextIsADraft_untilTheReturnSendsIt() {
        type(.addUnknown)
        queue("go")

        clock.advance(by: 3600)
        #expect(delivered == [])
        type(.submit)
        clock.advance(by: 0)

        #expect(delivered == ["go"])
    }

    @Test func aReturnAfterATypedBackslashIsANewline_andTheNextReturnSends() {
        type(.add("a"), .add("\\"))
        queue("go")

        type(.submit)
        clock.advance(by: 3600)
        #expect(delivered == [], "Claude Code took the backslash and Return as a newline")

        type(.submit)
        clock.advance(by: 0)
        #expect(delivered == ["go"])
    }

    @Test func aMovedCursorLeavesTheDraftUncounted_soBackspaceAtThePromptStartNeverEndsIt() {
        type(.add("x"))
        queue("go")

        type(.move, .removeOne)
        clock.advance(by: 3600)
        #expect(delivered == [], "the Backspace deleted nothing, so x is still unsent")

        type(.submit)
        clock.advance(by: 0)
        #expect(delivered == ["go"])
    }

    @Test func aReturnAfterABackslashStaysANewline_throughKeysThatOnlyMoveTheCursor() {
        type(.add("x"), .add("\\"))
        queue("go")

        type(.move, .move, .submit)
        clock.advance(by: 3600)
        #expect(delivered == [], "Claude Code took the backslash and Return as a newline")

        type(.submit)
        clock.advance(by: 0)
        #expect(delivered == ["go"])
    }

    @Test func aKeyThatMovesWithoutWritingStartsNoDraft() {
        type(.move)
        queue("go")
        #expect(delivered == [], "the quiet pause still holds it")

        clock.advance(by: PaneDrafts.quiet)

        #expect(delivered == ["go"])
    }

    @Test func aKeyThatEditsNothingLeavesTheDraft() {
        type(.add("half"))
        queue("go")

        type(.none)
        clock.advance(by: 3600)

        #expect(delivered == [])
    }

    @Test func aQueuedMessageWaitsOutAnAgentThatBlocks() {
        type(.add("x"))
        queue("go")
        type(.clear)

        blocked = true
        clock.advance(by: PaneDrafts.quiet)
        #expect(delivered == [], "a paste would answer the user's prompt")

        blocked = false
        clock.advance(by: PaneDrafts.blockedRecheck)

        #expect(delivered == ["go"])
    }

    @Test func theBlockedCapStartsWhenTheDraftIsSent_notWhenTheMessageWasQueued() {
        type(.add("x"))
        queue("go")
        clock.advance(by: PaneDrafts.longestBlockedHold + 300)

        type(.submit)
        blocked = true
        clock.advance(by: 0)
        clock.advance(by: PaneDrafts.blockedRecheck)
        blocked = false
        clock.advance(by: PaneDrafts.blockedRecheck)

        #expect(dropped == [])
        #expect(delivered == ["go"])
    }

    @Test func queuedMessagesKeepTheirOrderThroughABlock_soANewerOneNeverPassesThem() {
        type(.add("x"))
        queue("a")
        queue("b")

        type(.submit)
        blocked = true
        clock.advance(by: 0)
        blocked = false
        #expect(drafts.isHolding(surface), "the two are still held")
        queue("c")
        clock.advance(by: PaneDrafts.blockedRecheck)

        #expect(delivered == ["a", "b", "c"])
    }
}
