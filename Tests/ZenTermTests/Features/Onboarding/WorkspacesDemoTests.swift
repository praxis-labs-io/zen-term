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
        let clock = ManualClock()
        let lifetime: ShowcaseLifetime
        let sidebar: SampleSidebar
        let tabs: SampleTabStrip

        init() throws {
            lifetime = ShowcaseLifetime(clock: clock)
            let context = OnboardingScreenContext(lifetime: lifetime, direction: .forward, advance: {})
            let stops = screen.mount(context).focusStops
            sidebar = try #require(stops[0] as? SampleSidebar)
            tabs = try #require(stops[1] as? SampleTabStrip)
        }

        var place: Place { Place(workspace: screen.demo.workspace, tab: screen.demo.tab) }
    }

    private static let first = Motion.Sample.firstMove
    private static let interval = Motion.Sample.interval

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
        #expect(workspaces.allSatisfy { $0.tabs.count >= 2 && $0.tabs.allSatisfy { !$0.panes.isEmpty } })
    }

    @Test func tourAlternatesTabsWithMachines() throws {
        let mounted = try Mounted()
        mounted.clock.advance(by: Self.first - 0.1)
        #expect(mounted.place == Place(workspace: 0, tab: 0))
        mounted.clock.advance(by: 0.1)
        var visited = [mounted.place]
        for _ in 0..<4 {
            mounted.clock.advance(by: Self.interval)
            visited.append(mounted.place)
        }
        #expect(
            visited == [
                Place(workspace: 0, tab: 1), Place(workspace: 2, tab: 0), Place(workspace: 2, tab: 1),
                Place(workspace: 0, tab: 1), Place(workspace: 0, tab: 0),
            ])
        #expect(mounted.sidebar.selection == 0)
    }

    @Test func aChoiceRestartsTheIntervalFromThere() throws {
        let mounted = try Mounted()
        mounted.clock.advance(by: Self.first + Self.interval - 0.1)
        mounted.sidebar.onSelect?(1)
        #expect(mounted.place == Place(workspace: 1, tab: 0))
        mounted.clock.advance(by: Self.interval - 0.1)
        #expect(mounted.place == Place(workspace: 1, tab: 0))
        mounted.clock.advance(by: 0.1)
        #expect(mounted.place == Place(workspace: 1, tab: 1))
    }

    @Test func keyboardFocusInEitherControlHoldsTheTour() throws {
        let mounted = try Mounted()
        for stop in [mounted.sidebar, mounted.tabs] as [NSView] {
            let place = mounted.place
            _ = stop.becomeFirstResponder()
            mounted.clock.advance(by: Self.interval * 3)
            #expect(mounted.place == place)
            _ = stop.resignFirstResponder()
            mounted.clock.advance(by: Self.interval - 0.1)
            #expect(mounted.place == place)
            mounted.clock.advance(by: 0.1)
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

    @Test func theFixtureOutlivesItsVisitAndTheTourDoesNot() throws {
        let mounted = try Mounted()
        mounted.tabs.onSelect?(2)
        mounted.lifetime.cancel()
        #expect(!mounted.clock.hasPendingWork)
        let next = ShowcaseLifetime(clock: mounted.clock)
        _ = mounted.screen.mount(OnboardingScreenContext(lifetime: next, direction: .backward, advance: {}))
        #expect(mounted.place == Place(workspace: 0, tab: 2))
        next.cancel()
        #expect(!mounted.clock.hasPendingWork)
    }
}

@Suite(.leakChecked)
struct SampleTourTests {
    @Test(ReducedMotion(enabled: false)) func overlappingHoldsResumeAfterAFullInterval() {
        let clock = ManualClock()
        var moves = 0
        let tour = SampleTour(clock: clock, every: 4) { moves += 1 }
        tour.hold(.hidden, true)
        tour.start(after: 2)
        clock.advance(by: 10)
        tour.hold(.pointer, true)
        tour.hold(.hidden, false)
        clock.advance(by: 10)
        tour.restart()
        #expect(moves == 0)
        #expect(!clock.hasPendingWork)
        tour.hold(.pointer, false)
        clock.advance(by: 3.9)
        #expect(moves == 0)
        clock.advance(by: 0.1)
        #expect(moves == 1)
        tour.cancel()
        tour.hold(.pointer, true)
        tour.hold(.pointer, false)
        tour.restart()
        #expect(!clock.hasPendingWork)
    }

    @Test(ReducedMotion(enabled: false)) func thePointerInTheExampleHoldsTheTour() throws {
        let clock = ManualClock()
        var moves = 0
        let tour = SampleTour(clock: clock, every: 4) { moves += 1 }
        let stage = SampleStage(sidebar: [], selection: 0)
        stage.pause(tour)
        tour.start(after: 2)
        stage.mouseEntered(with: try crossing(.mouseEntered))
        clock.advance(by: 10)
        #expect(moves == 0)
        stage.mouseExited(with: try crossing(.mouseExited))
        clock.advance(by: 4)
        #expect(moves == 1)
        tour.cancel()
    }

    @Test(ReducedMotion(enabled: nil)) func reducedMotionStopsTheTourUntilItIsTurnedOff() {
        var isReduced = true
        Motion.isReduceMotionEnabled = { isReduced }
        let clock = ManualClock()
        var moves = 0
        let tour = SampleTour(clock: clock, every: 4) { moves += 1 }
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
