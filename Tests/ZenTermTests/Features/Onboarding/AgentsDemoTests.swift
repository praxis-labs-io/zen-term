import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm
@testable import ZenTermAppTestSupport

extension Motion.AgentSample {
    fileprivate static var noticeEntrance: TimeInterval { delegate + inspect + report + finishSpec + block }
}

@Suite(.leakChecked, ReducedMotion(enabled: false))
struct AgentsDemoTests {
    private static let status = 0
    private static let helper = 1
    private static let spec = 2
    private static let deploy = 3

    private struct Mounted {
        let screen = AgentsScreen()
        let clock = ManualClock()
        let lifetime: ShowcaseLifetime
        private let stops: [NSView]

        var sidebar: SampleSidebar? { stops[0] as? SampleSidebar }
        var tabs: SampleTabStrip? { stops[1] as? SampleTabStrip }
        var dismiss: AppButton? { stops[2] as? AppButton }
        var switchButton: AppButton? { stops[3] as? AppButton }
        var showsToast: Bool { !stops[2].isHiddenOrHasHiddenAncestor }
        var selection: Int { screen.demo.selection }

        init() {
            lifetime = ShowcaseLifetime(clock: clock)
            let context = OnboardingScreenContext(lifetime: lifetime, direction: .forward, advance: {})
            stops = screen.mount(context).focusStops
        }

        func select(_ index: Int) { sidebar?.onSelect?(index) }
    }

    private static let move = Motion.AgentSample.attentionMove
    private static let replay = Motion.AgentSample.noticeReplay

    @Test func aHelperKeepsItsParentsTab() {
        var demo = AgentsDemo()
        demo.select(Self.helper)
        #expect(demo.tab == 0)
        #expect(demo.helper == Self.helper)
        #expect(demo.tabs == [Self.status, Self.spec, Self.deploy])
        demo.select(demo.parent)
        #expect(demo.helper == nil)
        #expect(demo.selection == Self.status)
    }

    @Test func theExampleVisitsTheWaitingAgentOnce() {
        let mounted = Mounted()
        mounted.clock.advance(by: Motion.AgentSample.delegate + Motion.AgentSample.inspect)
        #expect(mounted.selection == Self.helper)
        #expect(!mounted.showsToast)
        mounted.clock.advance(by: Motion.AgentSample.report)
        #expect(mounted.selection == Self.status)
        #expect(mounted.screen.demo.conversations[Self.helper].state == .done)
        mounted.clock.advance(by: Motion.AgentSample.finishSpec + Motion.AgentSample.block)
        #expect(mounted.showsToast)
        mounted.clock.advance(by: Self.move - 0.1)
        #expect(mounted.selection == Self.status)
        mounted.clock.advance(by: 0.1)
        #expect(mounted.selection == Self.deploy)
        #expect(!mounted.screen.demo.showsNotice)
        mounted.select(Self.status)
        mounted.clock.advance(by: 60)
        #expect(mounted.selection == Self.status)
    }

    @Test func aChoiceResumesTowardTheWaitingAgentAfterReading() {
        let mounted = Mounted()
        mounted.select(Self.spec)
        mounted.clock.advance(by: Motion.Sample.interval)
        #expect(mounted.selection == Self.spec)
        mounted.clock.advance(by: Motion.Sample.readingBeat + 0.01)
        #expect(mounted.selection == Self.deploy)
        mounted.select(Self.spec)
        mounted.clock.advance(by: 60)
        #expect(mounted.selection == Self.spec)
    }

    @Test func choosingWhatIsAlreadySelectedRenewsThePause() {
        let mounted = Mounted()
        mounted.tabs?.onSelect?(0)
        mounted.clock.advance(by: Motion.Sample.interval)
        mounted.tabs?.onSelect?(0)
        mounted.clock.advance(by: Motion.Sample.interval)
        #expect(mounted.selection == Self.status)
        mounted.clock.advance(by: Motion.Sample.readingBeat + 0.01)
        #expect(mounted.selection == Self.deploy)
    }

    @Test func dismissingDefersTheVisitUntilTheNoticeReturnsAndCanBeRead() {
        let mounted = Mounted()
        mounted.clock.advance(by: Motion.AgentSample.noticeEntrance)
        #expect(mounted.showsToast)
        mounted.dismiss?.performClick(nil)
        #expect(!mounted.screen.demo.showsNotice)
        mounted.select(Self.helper)
        mounted.clock.advance(by: Self.replay - 0.1)
        #expect(!mounted.screen.demo.showsNotice)
        mounted.clock.advance(by: 0.11)
        #expect(mounted.screen.demo.showsNotice)
        #expect(mounted.selection == Self.helper)
        mounted.clock.advance(by: Self.move - 0.1)
        #expect(mounted.selection == Self.helper)
        mounted.clock.advance(by: 0.11)
        #expect(mounted.selection == Self.deploy)
    }

    @Test(ReducedMotion(enabled: true)) func aDismissedNoticeLeavesTheScreenAndReturns() {
        let landings = MotionLandings()
        Motion.landing = landings.hold
        let mounted = Mounted()
        mounted.dismiss?.performClick(nil)
        landings.land()
        #expect(!mounted.showsToast)
        mounted.switchButton?.performClick(nil)
        #expect(mounted.selection == Self.status)
        mounted.clock.advance(by: Self.replay)
        #expect(mounted.showsToast)
    }

    @Test func leavingTheWaitingAgentBringsTheNoticeBack() {
        let mounted = Mounted()
        mounted.clock.advance(by: Motion.AgentSample.noticeEntrance)
        mounted.dismiss?.performClick(nil)
        mounted.select(Self.deploy)
        #expect(!mounted.screen.demo.showsNotice)
        mounted.select(Self.spec)
        #expect(mounted.screen.demo.showsNotice)
        mounted.clock.advance(by: Motion.pageSlideDuration)
        #expect(mounted.showsToast)
    }

    @Test func switchGoesToTheWaitingAgent() {
        let mounted = Mounted()
        mounted.clock.advance(by: Motion.AgentSample.noticeEntrance)
        mounted.switchButton?.performClick(nil)
        #expect(mounted.selection == Self.deploy)
        #expect(!mounted.screen.demo.showsNotice)
    }

    @Test func onlyTheVisibleTerminalsPlay() {
        let mounted = Mounted()
        let waiting = mounted.screen.demo.conversations[Self.helper].session.remaining
        mounted.clock.advance(by: 1)
        #expect(mounted.screen.demo.conversations[Self.helper].session.remaining == waiting)
        mounted.select(Self.spec)
        let left = mounted.screen.demo.conversations[Self.status].session.remaining
        #expect(left > 0)
        mounted.clock.advance(by: 60)
        #expect(mounted.screen.demo.conversations[Self.status].session.remaining == left)
        #expect(mounted.screen.demo.conversations[Self.spec].session.remaining == 0)
        #expect(mounted.screen.demo.conversations[Self.helper].session.remaining == waiting)
        mounted.select(Self.helper)
        mounted.clock.advance(by: 60)
        #expect(mounted.screen.demo.conversations[Self.helper].session.remaining == 0)
    }

    @Test(ReducedMotion(enabled: true)) func reducedMotionShowsEverythingAndMovesNothing() {
        let landings = MotionLandings()
        Motion.landing = landings.hold
        let mounted = Mounted()
        #expect(mounted.showsToast)
        #expect(mounted.screen.demo.conversations[Self.status].session.remaining == 0)
        mounted.clock.advance(by: 60)
        #expect(mounted.selection == Self.status)
        mounted.select(Self.helper)
        #expect(mounted.screen.demo.conversations[Self.helper].session.remaining == 0)
        mounted.select(Self.deploy)
        landings.land()
        #expect(!mounted.showsToast)
        mounted.select(Self.spec)
        #expect(mounted.showsToast)
    }

    @Test func theNoticeWaitsToReturnUntilTheExampleIsSeenAgain() {
        final class Fixture { var demo = AgentsDemo() }
        let fixture = Fixture()
        let clock = ManualClock()
        let example = AgentsExample(clock: clock, read: { fixture.demo }, write: { $0(&fixture.demo) })
        example.start()
        clock.advance(by: Motion.AgentSample.noticeEntrance)
        (example.focusStops[2] as? AppButton)?.performClick(nil)
        example.stage.onVisibilityChange?(false)
        clock.advance(by: 60)
        #expect(fixture.demo.isNoticeDismissed)
        example.stage.onVisibilityChange?(true)
        clock.advance(by: Self.replay - 0.1)
        #expect(fixture.demo.isNoticeDismissed)
        clock.advance(by: 0.11)
        #expect(!fixture.demo.isNoticeDismissed)
        example.stop()
    }

    @Test func theKeyboardMinimizesAHelperFromTheSidebar() throws {
        let mounted = Mounted()
        mounted.select(Self.helper)
        let sidebar = try #require(mounted.sidebar)
        _ = sidebar.becomeFirstResponder()
        sidebar.keyDown(with: try TypedKey.arrowUp.event())
        sidebar.keyDown(with: try TypedKey.returnKey.event())
        #expect(mounted.selection == Self.status)
        #expect(mounted.screen.demo.helper == nil)
    }

    @Test func leavingTheStepLeavesNothingScheduled() {
        let mounted = Mounted()
        mounted.clock.advance(by: Motion.AgentSample.noticeEntrance)
        mounted.dismiss?.performClick(nil)
        mounted.select(Self.spec)
        mounted.select(Self.helper)
        mounted.lifetime.cancel()
        #expect(!mounted.clock.hasPendingWork)
    }
}
