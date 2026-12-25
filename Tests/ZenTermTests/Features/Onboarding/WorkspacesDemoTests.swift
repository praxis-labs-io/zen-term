import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm
@testable import ZenTermAppTestSupport

@Suite(.leakChecked, ReducedMotion(enabled: false))
struct WorkspacesDemoTests {
    private struct Place: Equatable {
        let workspace: Int
        let tab: Int
    }

    private struct Mounted {
        let screen = WorkspacesScreen()
        let clock: ManualClock
        let lifetime: ShowcaseLifetime
        let sidebar: SampleSidebar
        let tabs: SampleTabStrip

        init(clock: ManualClock = ManualClock(), running main: MainClock? = nil) throws {
            self.clock = clock
            lifetime = ShowcaseLifetime(clock: main ?? clock)
            let context = OnboardingScreenContext(lifetime: lifetime, direction: .forward, advance: {})
            let stops = screen.mount(context).orderedFocusStops()
            sidebar = try #require(stops[0] as? SampleSidebar)
            tabs = try #require(stops[1] as? SampleTabStrip)
        }

        // How long the tour waits here: a full interval, or for the terminals and a beat to read them.
        var pace: TimeInterval {
            max(Motion.Sample.interval, screen.demo.session.remaining + Motion.Sample.readingBeat)
        }

        var place: Place { Place(workspace: screen.demo.workspace, tab: screen.demo.tab) }
    }

    private static let interval = Motion.Sample.interval

    @Test func keyboardActionsFollowTheCurrentWorkspace() throws {
        let screen = WorkspacesScreen()
        let lifetime = ShowcaseLifetime(clock: ManualClock())
        defer { lifetime.cancel() }
        let page = screen.mount(.init(lifetime: lifetime, direction: .forward, advance: {}))
        let sidebar = try #require(page.orderedFocusStops().first as? SampleSidebar)
        for workspace in [0, 2] {
            sidebar.onSelect?(workspace)
            let action = try #require(page.orderedFocusStops().last as? IconButton)
            #expect(action.acceptsFocus(during: .keyDown))
            #expect(!action.acceptsFocus(during: .leftMouseDown))
            #expect(!screen.demo.session.isExpanded)
            action.onClick()
            #expect(screen.demo.session.isExpanded)
        }
    }

    @Test func eachWorkspaceKeepsItsTab() {
        var demo = WorkspacesDemo()
        #expect(demo.selectTab(2) == .fromRight)
        #expect(demo.selectWorkspace(3) == .fromBottom)
        #expect(demo.tab == 0)
        #expect(demo.selectTab(1) == .fromRight)
        #expect(demo.selectWorkspace(0) == .fromTop)
        #expect(demo.tab == 2)
        #expect(demo.selectTab(1) == .fromLeft)
        #expect(demo.selectWorkspace(3) == .fromBottom)
        #expect(demo.tab == 1)
        #expect(demo.selectTab(1) == nil)
        #expect(demo.selectWorkspace(3) == nil)
    }

    @Test func everyWorkspaceHasTwoTabsAndItsOwnLayout() {
        let demo = WorkspacesDemo()
        let workspaces = demo.machines.flatMap(\.workspaces)
        #expect(demo.machines.map(\.workspaces.count) == [2, 2])
        #expect(
            workspaces.allSatisfy {
                $0.tabs.count >= 2
                    && $0.tabs.allSatisfy { !$0.headers.isEmpty && $0.headers.count == $0.session.terminals.count }
            })
    }

    @Test func tourAlternatesTabsWithMachines() throws {
        let mounted = try Mounted()
        #expect(mounted.pace > Self.interval)
        mounted.clock.advance(by: mounted.pace - 0.1)
        #expect(mounted.place == Place(workspace: 0, tab: 0))
        #expect(mounted.screen.demo.session.remaining == 0)
        mounted.clock.advance(by: 0.1)
        var visited = [mounted.place]
        for _ in 0..<4 {
            mounted.clock.advance(by: mounted.pace + 0.01)
            visited.append(mounted.place)
        }
        #expect(
            visited == [
                Place(workspace: 0, tab: 1), Place(workspace: 2, tab: 0), Place(workspace: 2, tab: 1),
                Place(workspace: 1, tab: 0), Place(workspace: 1, tab: 1),
            ])
    }

    @Test func aLateMainThreadNeverCutsOffTheTerminals() throws {
        let clock = ManualClock()
        let mounted = try Mounted(clock: clock, running: LateClock(clock))
        var finishedAt: Date?
        while mounted.place == Place(workspace: 0, tab: 0), clock.now.timeIntervalSinceReferenceDate < 60 {
            clock.advance(by: 0.1)
            if finishedAt == nil, mounted.screen.demo.session.remaining == 0 { finishedAt = clock.now }
        }
        #expect(mounted.place == Place(workspace: 0, tab: 1))
        let finished = try #require(finishedAt)
        #expect(clock.now.timeIntervalSince(finished) > Motion.Sample.readingBeat - 0.1)
    }

    @Test func aHoldReleasedWhileTheTerminalsPlayStillGetsAFullInterval() throws {
        let mounted = try Mounted()
        while !mounted.screen.demo.session.isExpanded { mounted.clock.advance(by: 0.1) }
        _ = mounted.tabs.becomeFirstResponder()
        while mounted.screen.demo.session.remaining > 1 { mounted.clock.advance(by: 0.1) }
        _ = mounted.tabs.resignFirstResponder()
        mounted.clock.advance(by: Self.interval - 0.1)
        #expect(mounted.place == Place(workspace: 0, tab: 0))
        mounted.clock.advance(by: 0.2)
        #expect(mounted.place == Place(workspace: 0, tab: 1))
    }

    @Test func aChoiceRestartsTheIntervalFromThere() throws {
        let mounted = try Mounted()
        mounted.clock.advance(by: mounted.pace - 0.1)
        mounted.sidebar.onSelect?(1)
        #expect(mounted.place == Place(workspace: 1, tab: 0))
        mounted.clock.advance(by: Motion.Sample.readingBeat + Self.interval - 0.1)
        #expect(mounted.place == Place(workspace: 1, tab: 0))
        mounted.clock.advance(by: 0.2)
        #expect(mounted.place == Place(workspace: 1, tab: 1))
    }

    @Test func aHoldAtTheDrawerCueLeavesClaudeVisibleUntilRelease() throws {
        let mounted = try Mounted()
        _ = mounted.tabs.becomeFirstResponder()
        mounted.clock.advance(by: 30)
        #expect(mounted.screen.demo.session.expandsNext)
        _ = mounted.tabs.resignFirstResponder()
        mounted.clock.advance(by: 1)
        #expect(mounted.screen.demo.session.isExpanded)
        mounted.lifetime.cancel()
        #expect(!mounted.clock.hasPendingWork)
    }

    @Test func keyboardFocusInEitherControlHoldsTheTour() throws {
        let mounted = try Mounted()
        for stop in [mounted.sidebar, mounted.tabs] as [NSView] {
            let place = mounted.place
            _ = stop.becomeFirstResponder()
            mounted.clock.advance(by: Self.interval * 3)
            #expect(mounted.place == place)
            _ = stop.resignFirstResponder()
            let delay = mounted.pace
            mounted.clock.advance(by: delay - 0.1)
            #expect(mounted.place == place)
            mounted.clock.advance(by: 0.11)
            #expect(mounted.place != place)
        }
    }

    @Test func keysWalkTheRowsAndTabs() throws {
        let mounted = try Mounted()
        _ = mounted.sidebar.becomeFirstResponder()
        mounted.sidebar.keyDown(with: try TypedKey.arrowDown.event())
        #expect(mounted.place == Place(workspace: 0, tab: 0))
        mounted.sidebar.keyDown(with: try TypedKey.returnKey.event())
        #expect(mounted.place == Place(workspace: 1, tab: 0))
        _ = mounted.sidebar.resignFirstResponder()
        _ = mounted.tabs.becomeFirstResponder()
        mounted.tabs.keyDown(with: try TypedKey.arrowRight.event())
        #expect(mounted.place == Place(workspace: 1, tab: 1))
    }

    @Test func claudeIsAskedAloneThenTheServerOpensBesideItAndCompilesBeforeClaudeAnswers() {
        var session = WorkspacesDemo().session
        var seen: [String] = []
        while session.nextDelay != nil {
            session.advance()
            let text = String(describing: session.terminals) + (session.isExpanded ? "drawer" : "")
            for mark in ["request(", "drawer", "next dev", "Next.js", "Ready in", "Compiled in", "reply("]
            where text.contains(mark) && !seen.contains(mark) {
                seen.append(mark)
            }
        }
        #expect(seen == ["request(", "drawer", "next dev", "Next.js", "Ready in", "Compiled in", "reply("])
        #expect(session.terminals[1].input == nil)
    }

    @Test func everySecondTerminalStartsOutOfSight() {
        let sessions = WorkspacesDemo().machines.flatMap(\.workspaces).flatMap(\.tabs).map(\.session)
        let pairs = sessions.filter { $0.terminals.count > 1 }
        #expect(pairs.count == 2)
        #expect(pairs.map(\.isSplit) == [false, true])
        #expect(pairs.allSatisfy { !$0.isExpanded })
    }

    @Test func returningToATabShowsItsFinishedSessionAndOpenDrawer() throws {
        let mounted = try Mounted()
        mounted.clock.advance(by: 1)
        #expect(!mounted.screen.demo.session.isExpanded)
        mounted.clock.advance(by: 0.2)
        #expect(mounted.screen.demo.session.remaining > 0)
        mounted.tabs.onSelect?(1)
        #expect(mounted.screen.demo.session.remaining > 0)
        mounted.tabs.onSelect?(0)
        #expect(mounted.screen.demo.session.remaining == 0)
        #expect(mounted.screen.demo.session.isExpanded)
    }

    @Test(ReducedMotion(enabled: true)) func reducedMotionShowsEveryTabFinished() throws {
        let mounted = try Mounted()
        #expect(mounted.screen.demo.session.remaining == 0)
        mounted.tabs.onSelect?(1)
        #expect(mounted.screen.demo.session.remaining == 0)
        #expect(!mounted.clock.hasPendingWork)
    }

    @Test func theFixtureOutlivesItsVisitAndTheTourDoesNot() throws {
        let mounted = try Mounted()
        mounted.tabs.onSelect?(2)
        mounted.lifetime.cancel()
        #expect(!mounted.clock.hasPendingWork)
        #expect(mounted.screen.demo.session.remaining == 0)
        let next = ShowcaseLifetime(clock: mounted.clock)
        _ = mounted.screen.mount(OnboardingScreenContext(lifetime: next, direction: .backward, advance: {}))
        #expect(mounted.place == Place(workspace: 0, tab: 2))
        next.cancel()
        #expect(!mounted.clock.hasPendingWork)
    }
}

// Runs everything a tenth of a second after it was due.
private final class LateClock: MainClock {
    private let clock: ManualClock

    init(_ clock: ManualClock) { self.clock = clock }

    var now: Date { clock.now }

    func schedule(after seconds: TimeInterval, _ fire: @escaping () -> Void) -> Cancel {
        clock.schedule(after: seconds + 0.1, fire)
    }
}

@Suite(.leakChecked)
struct SampleTourTests {
    @Test(ReducedMotion(enabled: false)) func overlappingHoldsResumeAfterAFullInterval() {
        let clock = ManualClock()
        var moves = 0
        let tour = SampleTour(clock: clock, every: { 4 }, advance: { moves += 1 })
        tour.hold(.hidden, true)
        tour.start(after: 2)
        clock.advance(by: 10)
        tour.hold(.press, true)
        tour.hold(.hidden, false)
        clock.advance(by: 10)
        tour.restart()
        #expect(moves == 0)
        #expect(!clock.hasPendingWork)
        tour.hold(.press, false)
        clock.advance(by: 3.9)
        #expect(moves == 0)
        clock.advance(by: 0.1)
        #expect(moves == 1)
        tour.cancel()
        tour.hold(.press, true)
        tour.hold(.press, false)
        tour.restart()
        #expect(!clock.hasPendingWork)
    }

    @Test(ReducedMotion(enabled: false)) func enteringTheExampleDoesNotHoldTheTour() throws {
        let clock = ManualClock()
        var moves = 0
        let tour = SampleTour(clock: clock, every: { 4 }, advance: { moves += 1 })
        let stage = SampleStage(sidebar: [], selection: 0)
        stage.pause(tour)
        tour.start(after: 2)
        stage.mouseEntered(with: try crossing(.mouseEntered))
        clock.advance(by: 2)
        #expect(moves == 1)
        stage.mouseExited(with: try crossing(.mouseExited))
        clock.advance(by: 4)
        #expect(moves == 2)
        tour.cancel()
    }

    @Test(ReducedMotion(enabled: false)) func aPressAndRepeatedInputWaitForIdleButClickFocusDoesNot() {
        let clock = ManualClock()
        var moves = 0
        let tour = SampleTour(clock: clock) { moves += 1 }
        tour.start(after: Motion.Sample.interval)
        tour.hold(.press, true)
        tour.inputMode(keyboard: false, focused: false)
        tour.focusChanged(true)
        clock.advance(by: 30)
        #expect(moves == 0)
        tour.interact()
        tour.hold(.press, false)
        clock.advance(by: Motion.Sample.interval)
        tour.interact()
        clock.advance(by: Motion.Sample.readingBeat + Motion.Sample.interval - 0.01)
        #expect(moves == 0)
        clock.advance(by: 0.02)
        #expect(moves == 1)
        tour.inputMode(keyboard: true, focused: true)
        clock.advance(by: 30)
        #expect(moves == 1)
        tour.focusChanged(false)
        clock.advance(by: Motion.Sample.interval + 0.01)
        #expect(moves == 2)
        tour.interact()
        tour.cancel()
        #expect(!clock.hasPendingWork)
    }

    @Test(ReducedMotion(enabled: nil)) func reducedMotionStopsTheTourUntilItIsTurnedOff() {
        var isReduced = true
        Motion.isReduceMotionEnabled = { isReduced }
        let clock = ManualClock()
        var moves = 0
        let tour = SampleTour(clock: clock, every: { 4 }, advance: { moves += 1 })
        let stage = SampleStage(sidebar: [], selection: 0)
        let center = NotificationCenter()
        stage.pause(tour, center: center)
        tour.start(after: 2)
        clock.advance(by: 10)
        #expect(moves == 0)
        #expect(!clock.hasPendingWork)
        isReduced = false
        center.post(name: .configDidChange, object: nil)
        clock.advance(by: 4)
        #expect(moves == 1)
        isReduced = true
        center.post(name: .configDidChange, object: nil)
        clock.advance(by: 10)
        #expect(moves == 1)
        tour.cancel()
    }

    private func crossing(_ type: NSEvent.EventType) throws -> NSEvent {
        try #require(
            NSEvent.enterExitEvent(
                with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                eventNumber: 0, trackingNumber: 0, userData: nil))
    }
}

@Suite(.leakChecked)
struct SampleSessionPlayerTests {
    @Test(ReducedMotion(enabled: false)) func thePageReplyWaitsForTheFirstPaint() {
        let clock = ManualClock()
        let player = SampleSessionPlayer(clock: clock)
        var kept = PagesDemo.examples[0].session
        _ = player.play(kept) { [weak player] session in
            kept = session
            if session.isExpanded { player?.waitForPage(true) }
        }
        clock.advance(by: 30)
        #expect(kept.isExpanded)
        #expect(kept.nextDelay != nil)
        player.waitForPage(false)
        clock.advance(by: 1)
        #expect(kept.nextDelay == nil)
        player.stop()
        #expect(!clock.hasPendingWork)
    }

    private static let session = SampleSession(
        [SampleTerminal()],
        steps: [
            .init(delay: 1, action: .type("ls")), .init(delay: 1, action: .submit),
            .init(delay: 1, action: .write([[.init(text: "src")]])), .init(delay: 1, action: .prompt),
        ])

    @Test(ReducedMotion(enabled: false)) func aCommandIsTypedRunAndAnswered() {
        let clock = ManualClock()
        let player = SampleSessionPlayer(clock: clock)
        var kept = Self.session
        _ = player.play(Self.session) { kept = $0 }
        clock.advance(by: 1)
        #expect(kept.terminals[0].input == "l")
        clock.advance(by: Motion.Sample.keystroke)
        #expect(kept.terminals[0].input == "ls")
        clock.advance(by: 1)
        #expect(kept.terminals[0].input == nil)
        #expect(kept.terminals[0].blocks == [.output([SampleTerminal.command("ls")])])
        clock.advance(by: 2)
        #expect(kept.terminals[0].input == "")
        #expect(kept.terminals[0].blocks == [.output([SampleTerminal.command("ls"), [.init(text: "src")]])])
        #expect(!clock.hasPendingWork)
    }

    @Test(ReducedMotion(enabled: false)) func aHiddenWindowHoldsTheSessionWhereItWas() {
        let clock = ManualClock()
        let player = SampleSessionPlayer(clock: clock)
        var kept = Self.session
        let shown = player.play(Self.session) { kept = $0 }
        clock.advance(by: 1)
        shown[0].onVisibilityChange?(false)
        clock.advance(by: 10)
        #expect(kept.terminals[0].input == "l")
        #expect(!clock.hasPendingWork)
        shown[0].onVisibilityChange?(true)
        clock.advance(by: Motion.Sample.keystroke)
        #expect(kept.terminals[0].input == "ls")
        let lateChange = shown[0].onVisibilityChange
        player.stop()
        lateChange?(false)
        lateChange?(true)
        #expect(!clock.hasPendingWork)
    }

    @Test(ReducedMotion(enabled: false)) func aClosedDrawerDoesNotKeepAHiddenSessionPlaying() {
        let clock = ManualClock()
        let player = SampleSessionPlayer(clock: clock)
        let session = SampleSession(
            [SampleTerminal(), SampleTerminal()],
            steps: [.init(delay: 1, action: .openDrawer), .init(delay: 1, action: .submit)])
        var kept = session
        let shown = player.play(session) { kept = $0 }
        shown[0].onVisibilityChange?(false)
        #expect(!clock.hasPendingWork)
        clock.advance(by: 10)
        #expect(!kept.isExpanded)
        shown[0].onVisibilityChange?(true)
        clock.advance(by: 1)
        #expect(kept.isExpanded)
        shown[0].onVisibilityChange?(false)
        #expect(clock.hasPendingWork)
        player.stop()
    }

    @Test(ReducedMotion(enabled: false)) func theSessionPlaysOnWhileEitherTerminalIsInSight() {
        let clock = ManualClock()
        let player = SampleSessionPlayer(clock: clock)
        let pair = SampleSession([SampleTerminal(), SampleTerminal()], steps: [.init(delay: 1, action: .submit)])
        var kept = pair
        let shown = player.play(pair) { kept = $0 }
        shown[0].onVisibilityChange?(false)
        #expect(clock.hasPendingWork)
        shown[1].onVisibilityChange?(false)
        #expect(!clock.hasPendingWork)
        shown[1].onVisibilityChange?(true)
        clock.advance(by: 1)
        #expect(kept.remaining == 0)
    }

    @Test(ReducedMotion(enabled: nil)) func reducedMotionTurnedOnShowsTheEnd() {
        var isReduced = false
        Motion.isReduceMotionEnabled = { isReduced }
        let clock = ManualClock()
        let center = NotificationCenter()
        let player = SampleSessionPlayer(clock: clock, center: center)
        var kept = Self.session
        _ = player.play(Self.session) { kept = $0 }
        clock.advance(by: 1)
        isReduced = true
        center.post(name: .configDidChange, object: nil)
        #expect(kept.terminals[0].input == "")
        #expect(!clock.hasPendingWork)
    }
}
