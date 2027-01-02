import Foundation
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct OnboardingLaunchTests {
    @Test func skippingEndsSetupForGood() throws {
        let defaults = try TemporaryDefaults.make()
        let first = try #require(OnboardingNavigation.begin(.launch, in: defaults))
        #expect(first.screen == .welcome)
        first.send(.advance)
        first.send(.skip)
        #expect(OnboardingNavigation.begin(.launch, in: defaults) == nil)
    }

    @Test func quitAndCloseKeepTheStepOnEntryIncludingBack() throws {
        let defaults = try TemporaryDefaults.make()
        for step in OnboardingNavigation.Screen.allCases {
            let visit = try #require(OnboardingNavigation.begin(.launch, in: defaults))
            #expect(visit.screen == step)
            visit.send(.dismiss)
            let resumed = try #require(OnboardingNavigation.begin(.launch, in: defaults))
            #expect(resumed.screen == step)
            resumed.send(step == .ready ? .back : .advance)
        }
        #expect(OnboardingNavigation.begin(.launch, in: defaults)?.screen == .agents)
    }

    @Test(
        arguments: [(-1, nil), (0, .welcome), (1, .workspaces), (6, .workspaces)]
            as [(Int, OnboardingNavigation.Screen?)])
    func theFirstOnboardingsProgressCarriesOver(saved: Int, expected: OnboardingNavigation.Screen?) throws {
        let defaults = try TemporaryDefaults.make()
        defaults.set(saved, forKey: "Onboarding.v1")
        let visit = OnboardingNavigation.begin(.launch, in: defaults)
        #expect(visit?.screen == expected)
        visit?.send(.advance)
        visit?.send(.dismiss)
        #expect(OnboardingNavigation.begin(.launch, in: defaults)?.screen == expected?.next)
    }

    @Test func aStepAddedBeforeTheSavedOneLeavesItsPlaceAlone() throws {
        let defaults = try TemporaryDefaults.make()
        defaults.set("pickers", forKey: "Onboarding.step")
        let visit = OnboardingNavigation.begin(.launch, in: defaults)
        #expect(visit?.screen == .pickers)
        visit?.send(.back)
        #expect(visit?.screen == .machines)
    }

    @Test func aStepThisVersionDoesNotKnowStartsOver() throws {
        let defaults = try TemporaryDefaults.make()
        defaults.set("a step from a newer version", forKey: "Onboarding.step")
        #expect(OnboardingNavigation.begin(.launch, in: defaults)?.screen == .welcome)
    }

    @Test func anotherCopyStillOnAStepCannotUndoCompletion() throws {
        let defaults = try TemporaryDefaults.make()
        let other = try #require(OnboardingNavigation.begin(.launch, in: defaults))
        let visit = try #require(OnboardingNavigation.begin(.launch, in: defaults))
        for _ in OnboardingNavigation.Screen.allCases { visit.send(.advance) }
        #expect(OnboardingNavigation.begin(.launch, in: defaults) == nil)
        other.send(.advance)
        #expect(OnboardingNavigation.begin(.launch, in: defaults) == nil)
    }

    @Test func helpRecoversTheCurrentVisitBeforeConsideringReplayAndRespectsBlockingModes() {
        let recovery = OnboardingPresentation.Recovery<NSObject>()
        #expect(recovery.request(hasSession: false, blocked: false) == .unavailable)
        #expect(recovery.request(hasSession: true, blocked: false) == .replay)
        #expect(recovery.request(hasSession: true, blocked: true) == .unavailable)
        recovery.window = NSObject()
        for session in [false, true] {
            #expect(recovery.request(hasSession: session, blocked: false) == .recover)
            #expect(recovery.request(hasSession: session, blocked: true) == .unavailable)
        }
    }

    @Test func dockLeavesAMinimizedTourAloneWhenASessionIsVisible() {
        let recovery = OnboardingPresentation.Recovery<NSObject>()
        let hidden = OnboardingPresentation.Source.dock(hasVisibleWindows: false, minimized: true)
        let visible = OnboardingPresentation.Source.dock(hasVisibleWindows: true, minimized: true)
        #expect(recovery.request(hasSession: true, blocked: false, via: hidden) == .unavailable)
        recovery.window = NSObject()
        #expect(recovery.request(hasSession: true, blocked: false, via: visible) == .unavailable)
        #expect(recovery.request(hasSession: true, blocked: false, via: hidden) == .recover)
        #expect(recovery.request(hasSession: true, blocked: true, via: hidden) == .unavailable)
        #expect(recovery.request(hasSession: false, blocked: false, via: visible) == .recover)
        let open = OnboardingPresentation.Source.dock(hasVisibleWindows: false, minimized: false)
        #expect(recovery.request(hasSession: true, blocked: false, via: open) == .unavailable)
        #expect(recovery.request(hasSession: false, blocked: false, via: open) == .recover)
        #expect(recovery.request(hasSession: true, blocked: false) == .recover)
    }

    @Test func cancellingQuitRestoresOnlyTheSameKeyVisitWithoutOverridingASwitch() throws {
        let recovery = OnboardingPresentation.Recovery<NSObject>()
        let original = NSObject()
        recovery.window = original
        var atPrompt = true
        var restored = 0
        let restore: (NSObject) -> Void = { _ in restored += 1 }
        recovery.afterCancel(wasKey: false, stillAtPrompt: { true }, restore: restore)?()
        #expect(restored == 0)
        let cancel = try #require(recovery.afterCancel(wasKey: true, stillAtPrompt: { atPrompt }, restore: restore))
        atPrompt = false
        cancel()
        #expect(restored == 0)
        atPrompt = true
        cancel()
        #expect(restored == 1)
        #expect(recovery.dismiss(original))
        let replacement = NSObject()
        recovery.window = replacement
        cancel()
        #expect(restored == 1)
        #expect(!recovery.dismiss(original))
        #expect(recovery.window === replacement)
    }

    @Test func lateRestoreReplacesTheTimeoutWindowButNotALiveReplaySource() {
        var visible = ["fresh", "restored"]
        func target() -> String? {
            ShowcaseWindow.focusTarget(returningTo: "fresh", fallback: "restored", isVisible: visible.contains)
        }
        #expect(target() == "fresh")
        visible.removeFirst()
        #expect(target() == "restored")
        visible.removeAll()
        #expect(target() == nil)
    }

    @Test func lateRestoreCanReplaceAnAutomaticHandoffButNotAUserResize() {
        let start = NSRect(x: 0, y: 0, width: 900, height: 560)
        let tour = NSRect(x: 50, y: 80, width: 1100, height: 800)
        let clamped = NSRect(x: 50, y: 80, width: 1200, height: 800)
        var fresh = LaunchWindowFrame(start)
        #expect(fresh.replacementFrame == nil)
        fresh.inherit(tour, from: start, applied: clamped)
        #expect(fresh.untouchedFrame == clamped)
        #expect(fresh.replacementFrame == tour)
        #expect(fresh.untouchedFrame != start)

        var moved = LaunchWindowFrame(start)
        moved.inherit(tour, from: clamped, applied: tour)
        #expect(moved.untouchedFrame != tour)
        #expect(moved.replacementFrame == nil)
    }

    @Test func chosenFoldersResumeInOrderWithoutLeakingIntoReplay() throws {
        let defaults = try TemporaryDefaults.make()
        let launch = try #require(OnboardingNavigation.begin(.launch, in: defaults))
        launch.send(.advance)
        let folders = [URL(fileURLWithPath: "/test/second"), URL(fileURLWithPath: "/test/first")]
        launch.saveFolders(folders)
        launch.send(.advance)
        launch.send(.back)
        launch.send(.dismiss)

        let replay = try #require(OnboardingNavigation.begin(.replay, in: defaults))
        #expect(replay.folders.isEmpty)
        replay.saveFolders([URL(fileURLWithPath: "/test/replay")])
        replay.send(.dismiss)

        let resumed = try #require(OnboardingNavigation.begin(.launch, in: defaults))
        #expect(resumed.screen == .workspaces)
        #expect(resumed.folders == folders)
        resumed.send(.skip)
        #expect(OnboardingNavigation.begin(.launch, in: defaults) == nil)
    }

    @Test func replayStartsAtWelcomeAndLeavesProgressAndCompletionAlone() throws {
        let defaults = try TemporaryDefaults.make()
        let launch = try #require(OnboardingNavigation.begin(.launch, in: defaults))
        while launch.screen != .agents { launch.send(.advance) }
        launch.send(.dismiss)
        for completed in [false, true] {
            let replay = try #require(OnboardingNavigation.begin(.replay, in: defaults))
            #expect(replay.screen == .welcome)
            replay.send(.advance)
            let next = OnboardingNavigation.begin(.launch, in: defaults)
            #expect(next?.screen == (completed ? nil : .agents))
            replay.send(.skip)
            #expect(OnboardingNavigation.begin(.launch, in: defaults)?.screen == (completed ? nil : .agents))
            next?.send(.skip)
        }
    }
}
