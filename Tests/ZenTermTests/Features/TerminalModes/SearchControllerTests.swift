import AppKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

nonisolated struct FirstTotalCase: Sendable, CustomTestStringConvertible {
    let name: String
    let rows: [String]
    let wrapping: Set<Int>
    let stepsToNewest: Bool
    var testDescription: String { name }
}

// Find's needle, steps, count and hand-off to scroll mode over a recording surface, with no window.
@MainActor
struct SearchControllerTests {
    private let clock = ManualClock()
    private let scrollMode = ScrollModeController()
    private let search: SearchController
    private let surface = RecordingSurface()
    private let host = RecordingModeHost()

    init() {
        search = SearchController(scrollMode: scrollMode, clock: clock)
        surface.start(TerminalSurfaceConfig())
    }

    private var grid: RecordingGrid { surface.recordingGrid }

    private func open(seed: String = "") {
        search.begin(surface: surface, panel: host, seed: seed)
    }

    private func field() throws -> FindField {
        try #require(host.findField, "find shows its field")
    }

    private final class EndSearchEcho: TerminalSurfaceDelegate {
        let search: SearchController
        init(search: SearchController) { self.search = search }
        func surfaceDidEndSearch(_ s: TerminalSurface) { search.backendEnded(from: s) }
    }

    @Test func aSelectionSpanningRowsSeedsItsFirstLine() throws {
        open(seed: "first line   \nsecond line\n")

        #expect(surface.searches.last == "first line")
        #expect(try field().needle == "first line")
    }

    @Test func anEmptySeedOpensTheFieldWithoutSearching() {
        open()

        #expect(search.isActive)
        #expect(surface.searches == [], "an empty needle is not a search")
    }

    @Test func aSeedArrivingOverAnOpenFieldReplacesTheNeedle() {
        open()
        search.typeForTesting("old")

        search.handle(.wanted(needle: "fresh"), from: surface, panel: host)

        #expect(surface.searches.last == "fresh", "a stale needle under the caret looks broken")
        #expect(host.findFieldShows == 1, "a second field would stack on the first")
    }

    @Test func beginningOverAnEditingFieldLeavesTheEditingStateAlone() {
        open()
        #expect(search.isEditing, "precondition")
        var changes = 0
        search.onActiveChanged = { _ in changes += 1 }

        open()

        #expect(changes == 0, "refocusing a focused field flickers the pane's render through unfocused")
        #expect(search.isEditing)
    }

    @Test func enteringScrollModeStepsOntoTheFirstMatch() {
        open()
        search.beginNeedleForTesting("error")

        search.enterScrollMode()

        #expect(surface.searchSteps == [.next])
    }

    @Test(arguments: [
        FirstTotalCase(
            name: "only in history", rows: Array(repeating: "", count: 24), wrapping: [], stepsToNewest: true),
        FirstTotalCase(
            name: "already on screen", rows: ["an error happened"] + Array(repeating: "", count: 23), wrapping: [],
            stepsToNewest: false),
        FirstTotalCase(
            name: "wrapped across two rows", rows: ["an err", "or happened"] + Array(repeating: "", count: 22),
            wrapping: [0], stepsToNewest: false),
        FirstTotalCase(
            name: "split by a newline", rows: ["an err", "or happened"] + Array(repeating: "", count: 22),
            wrapping: [], stepsToNewest: true),
    ])
    func theFirstTotalSelectsTheNewestMatch_onlyWhenNoneIsOnScreen(_ scene: FirstTotalCase) {
        surface.rows = scene.rows
        grid.wrappingRows = scene.wrapping
        open()
        search.beginNeedleForTesting("error")

        search.report(total: 3, from: surface)
        search.report(total: 3, from: surface)

        #expect(
            surface.searchSteps == (scene.stepsToNewest ? [.next] : []),
            "opening find never scrolls away from a match the reader sees")
    }

    @Test func aSelectionReportedWithNoStepPending_neverCountsAsTheSearchMovingTheViewport() {
        surface.rows[5] = "an error happened"
        open()
        search.beginNeedleForTesting("error")
        search.report(total: 1, from: surface)
        search.step(.next)
        search.report(selected: 0, start: nil, from: surface)
        surface.rows = Array(surface.rows.dropFirst(3)) + ["", "", ""]

        search.report(selected: 0, start: nil, from: surface)
        search.end()

        #expect(surface.scrolls == [], "the reader's own scroll or new output is not the search's to undo")
    }

    @Test func stepsFromTheFieldGoOlderAndNewerWithTheCaretStaying() {
        open()
        search.beginNeedleForTesting("error")
        search.report(total: 3, from: surface)
        search.report(selected: 0, start: nil, from: surface)

        search.step(.next)
        search.step(.previous)

        #expect(surface.searchSteps == [.next, .next, .previous])
        #expect(search.isEditing, "stepping keeps the caret in the field")
        #expect(!scrollMode.isActive, "and no longer hands off to scroll mode")
    }

    @Test func aStepBeforeAnyMatchIsSelectedLandsOnTheNewestWhicheverWayItPoints() {
        open()
        search.typeForTesting("ls")

        search.step(.previous)

        #expect(surface.searches == ["ls"], "the debounced needle goes down first")
        #expect(surface.searchSteps == [.next])
    }

    @Test func theCountClimbingDoesNotStepOncePerReport() {
        surface.rows = Array(repeating: "", count: 24)
        open()
        search.beginNeedleForTesting("error")

        search.report(total: 1, from: surface)
        search.report(total: 2, from: surface)
        search.report(total: 9, from: surface)

        #expect(surface.searchSteps == [.next], "once per needle, not once per report")
    }

    @Test func enteringScrollModeAfterTheNewestIsSelectedStaysOnIt() {
        surface.rows = Array(repeating: "", count: 24)
        open()
        search.beginNeedleForTesting("error")
        search.report(total: 3, from: surface)
        search.report(selected: 0, start: nil, from: surface)

        search.enterScrollMode()

        #expect(surface.searchSteps == [.next], "the first total's step is the only one")
    }

    @Test func aSelectionWithNoStartLeavesNoEarlierMatchForTheHandOff() {
        surface.rows[5] = "an error happened"
        grid.cursorPoint = TerminalGridPoint(row: 11, column: 0)
        open()
        search.beginNeedleForTesting("error")
        search.step(.next)
        search.report(selected: 0, start: grid.mark(TerminalGridPoint(row: 5, column: 3)), from: surface)
        search.step(.next)
        search.report(selected: 1, start: nil, from: surface)

        search.enterScrollMode()

        #expect(
            scrollMode.cursor == TerminalGridPoint(row: 11, column: 0),
            "on the shell cursor, not the match the step before")
    }

    @Test func leavingPutsTheViewportBackAtTheBottom() {
        surface.rows = Array(repeating: "", count: 24)
        grid.viewportTop = 500
        open()
        search.beginNeedleForTesting("error")
        search.report(total: 3, from: surface)
        grid.viewportTop = 0
        search.report(selected: 0, start: nil, from: surface)
        #expect(surface.scrolls == [], "precondition: the step moved it, not a scroll")

        search.end()

        #expect(surface.scrolls == [.bottom])
    }

    @Test func aNeedleThatStopsMatchingGivesTheViewportBack() {
        surface.rows = Array(repeating: "", count: 24)
        grid.viewportTop = 500
        open()
        search.beginNeedleForTesting("error")
        search.report(total: 3, from: surface)
        grid.viewportTop = 0
        search.report(selected: 0, start: nil, from: surface)

        search.beginNeedleForTesting("errorx")
        search.report(total: 0, from: surface)

        #expect(surface.scrolls == [.bottom])
    }

    @Test func aSearchThatNeverMovedTheViewportDoesNotScrollOnTheWayOut() {
        surface.rows[5] = "an error happened"
        open()
        search.beginNeedleForTesting("error")
        search.report(total: 1, from: surface)
        search.report(selected: 0, start: nil, from: surface)
        #expect(surface.searchSteps == [], "precondition: a match on screen selects nothing")

        search.end()

        #expect(surface.scrolls == [], "a reader scrolled up must not be thrown to the bottom")
    }

    @Test func theViewportGoesBackWhereTheReaderHadItNotToTheBottom() {
        surface.rows = Array(repeating: "", count: 24)
        grid.viewportTop = 500
        open()
        search.report(position: TerminalScrollPosition(total: 5000, offset: 500, viewport: 24), from: surface)
        search.typeForTesting("error")
        search.report(total: 3, from: surface)
        grid.viewportTop = 120
        search.report(selected: 0, start: nil, from: surface)
        search.report(position: TerminalScrollPosition(total: 5000, offset: 120, viewport: 24), from: surface)

        search.end()

        #expect(surface.scrolls == [.lines(380)], "back by exactly what the search moved")
    }

    @Test func aReaderInTheirOwnScrollModeIsLeftWhereTheSearchTookThem() {
        surface.rows = Array(repeating: "", count: 24)
        grid.viewportTop = 500
        scrollMode.begin(surface: surface, panel: host)
        open()
        search.beginNeedleForTesting("error")
        search.report(total: 3, from: surface)
        grid.viewportTop = 0
        search.report(selected: 0, start: nil, from: surface)

        search.end()

        #expect(surface.scrolls == [], "yanking them to the bottom would undo what they found")
        #expect(scrollMode.isActive)
    }

    @Test func endingLeavesTheScrollModeThatFindStarted() {
        open()
        search.enterScrollMode()
        #expect(scrollMode.isActive, "the hand-off brings it up")

        search.end()

        #expect(!scrollMode.isActive)
    }

    @Test func aScrollModeTheReaderStartedThemselvesSurvivesTheSearch() {
        scrollMode.begin(surface: surface, panel: host)
        open()
        search.enterScrollMode()

        search.end()

        #expect(scrollMode.isActive, "they put themselves there and keep it")
    }

    @Test func aReaderOwnedScrollModeKeepsItsCursorWhenTheFieldCloses() {
        scrollMode.begin(surface: surface, panel: host)
        open()

        search.end()

        #expect(scrollMode.isActive)
        #expect(host.state != nil, "stripping the cursor off a live mode would leave it running unmarked")
    }

    @Test func handingOffBeforeTheSelectionArrivesDoesNotStepTwice() {
        surface.rows = Array(repeating: "", count: 24)
        open()
        search.beginNeedleForTesting("error")
        search.report(total: 3, from: surface)
        #expect(surface.searchSteps == [.next], "the first total asked for a match")

        search.enterScrollMode()

        #expect(surface.searchSteps == [.next], "the hand-off must not ask for another")
    }

    @Test func typingPastTheDebounceLeavesNothingPendingBehindIt() {
        surface.rows = Array(repeating: "", count: 24)
        open()
        search.typeForTesting("l")
        search.typeForTesting("line")
        #expect(surface.searches == ["line"], "precondition: one send, the immediate one")
        search.report(total: 3, from: surface)
        search.report(selected: 0, start: nil, from: surface)
        #expect(surface.searchSteps == [.next], "the first total stepped onto match 0")

        search.enterScrollMode()

        #expect(surface.searches == ["line"], "the hand-off must not re-send the needle")
        #expect(surface.searchSteps == [.next], "nor step past the match already selected")
    }

    @Test func aDebounceThatFiresOnItsOwnLeavesNothingPendingBehindIt() {
        surface.rows = Array(repeating: "", count: 24)
        open()
        search.typeForTesting("ls")

        clock.advance(by: SearchController.debounceDelay)
        #expect(surface.searches == ["ls"], "precondition: the timer sent it")

        search.report(total: 3, from: surface)
        search.report(selected: 0, start: nil, from: surface)
        #expect(surface.searchSteps == [.next], "the first total stepped onto match 0")

        search.enterScrollMode()

        #expect(surface.searches == ["ls"], "the hand-off must not re-send it")
        #expect(surface.searchSteps == [.next], "nor step past the match already selected")
    }

    @Test func handingOffSendsAShortNeedleBeforeSteppingIt() {
        open()
        search.typeForTesting("ls")
        #expect(surface.searches == [], "precondition: the debounce is holding it")

        search.enterScrollMode()

        #expect(surface.searches == ["ls"], "the needle goes down first")
        #expect(surface.searchSteps == [.next], "and only then does it step")
    }

    @Test func endingTheSearchTearsDownOnlyOnce() {
        let echo = EndSearchEcho(search: search)
        surface.delegate = echo
        surface.echoesEndSearch = true
        open()
        var closures = 0
        search.onActiveChanged = { active in if !active { closures += 1 } }

        search.end()

        #expect(surface.endSearchCount == 1)
        #expect(closures == 1, "the re-entrant pass must not run the teardown again")
        #expect(surface.scrolls == [], "nor scroll a second time")
    }

    @Test func theBackendEndingTheSearchClosesTheFieldWithoutCallingBack() {
        open()

        search.backendEnded(from: surface)

        #expect(!search.isActive)
        #expect(host.findField == nil)
        #expect(surface.endSearchCount == 0)
    }

    @Test func aReportFromAnotherPaneIsIgnored() {
        let other = RecordingSurface()
        open()

        search.backendEnded(from: other)

        #expect(search.isActive, "a background pane must not close the focused field")
    }

    @Test func theCountReadsAnIndexWithTheCaretStillInTheField() throws {
        open()
        let field = try field()
        search.beginNeedleForTesting("error")

        search.report(total: 17, from: surface)
        search.report(selected: 0, start: nil, from: surface)
        #expect(field.countTextForTesting == "17 / 17", "opening lands on the newest")

        search.report(selected: 2, start: nil, from: surface)
        #expect(field.countTextForTesting == "15 / 17", "zero-based, and newest-first")
        #expect(search.isEditing)
    }

    @Test func aLargeCountGroupsItsThousands() throws {
        open()
        let field = try field()
        search.beginNeedleForTesting("error")

        search.report(total: 1204, from: surface)
        search.report(selected: 1086, start: nil, from: surface)

        #expect(field.countTextForTesting == "118 / 1,204")
    }

    @Test func theCountReadsInBufferOrderNotTheBackendsWalkOrder() throws {
        open()
        let field = try field()
        search.beginNeedleForTesting("error")
        search.report(total: 3, from: surface)
        search.enterScrollMode()

        search.report(selected: 0, start: nil, from: surface)
        #expect(field.countTextForTesting == "3 / 3", "the newest match is the last one down")

        search.report(selected: 2, start: nil, from: surface)
        #expect(field.countTextForTesting == "1 / 3", "the oldest is the one nearest the top")
    }

    @Test func noMatchesReadsAsWordsRatherThanAZero() throws {
        open()
        let field = try field()

        search.report(total: 0, from: surface)

        #expect(field.countTextForTesting == "No matches")
    }

    private func laidOutField() throws -> FindField {
        let field = try field()
        field.frame = NSRect(x: 0, y: 0, width: 320, height: 28)
        field.layoutSubtreeIfNeeded()
        return field
    }

    @Test func theFieldsDownButtonStepsToTheNewerMatch() throws {
        open()
        let field = try laidOutField()
        search.beginNeedleForTesting("error")
        search.report(total: 3, from: surface)
        search.report(selected: 0, start: nil, from: surface)

        try sendClick(to: field.newerButtonForTesting)

        #expect(surface.searchSteps == [.next, .previous])
    }

    @Test func theFieldsSteppersIgnoreClicksWhileThereIsNothingToStepTo() throws {
        open()
        let field = try laidOutField()
        search.beginNeedleForTesting("error")
        search.report(total: 0, from: surface)

        try sendClick(to: field.olderButtonForTesting)
        try sendClick(to: field.newerButtonForTesting)

        #expect(surface.searchSteps == [])
        #expect(field.countTextForTesting == "No matches")
    }
}
