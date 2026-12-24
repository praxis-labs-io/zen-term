import Foundation
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct OnboardingLaunchTests {
    @Test func aNewOnboardingVersionDoesNotDependOnAppLaunchHistory() throws {
        let defaults = try TemporaryDefaults.make()
        let first = try #require(OnboardingNavigation.begin(.launch, in: defaults))
        #expect(first.screen == .welcome)
        first.send(.advance)
        first.send(.skip)
        #expect(OnboardingNavigation.begin(.launch, in: defaults) == nil)
        #expect(OnboardingNavigation.begin(.launch, in: defaults, version: 2)?.screen == .welcome)
    }

    @Test func quitAndCloseKeepTheStepOnEntryIncludingBack() throws {
        let defaults = try TemporaryDefaults.make()
        for step in OnboardingNavigation.Screen.allCases {
            let visit = try #require(OnboardingNavigation.begin(.launch, in: defaults))
            #expect(visit.screen == step)
            visit.send(.dismiss)
            let resumed = try #require(OnboardingNavigation.begin(.launch, in: defaults))
            #expect(resumed.screen == step)
            resumed.send(step == .connect ? .back : .advance)
        }
        #expect(OnboardingNavigation.begin(.launch, in: defaults)?.screen == .pages)
    }

    @Test func finishPersistsBeforeTheOutroAndCannotBeUndoneByAnotherCopy() throws {
        let defaults = try TemporaryDefaults.make()
        let other = try #require(OnboardingNavigation.begin(.launch, in: defaults))
        let visit = try #require(OnboardingNavigation.begin(.launch, in: defaults))
        for _ in OnboardingNavigation.Screen.allCases { visit.send(.advance) }
        #expect(OnboardingNavigation.begin(.launch, in: defaults) == nil)
        other.send(.advance)
        #expect(OnboardingNavigation.begin(.launch, in: defaults) == nil)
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

    @Test func replayStartsAtWelcomeAndLeavesProgressAndCompletionAlone() throws {
        let defaults = try TemporaryDefaults.make()
        let launch = try #require(OnboardingNavigation.begin(.launch, in: defaults))
        launch.send(.advance)
        launch.send(.advance)
        launch.send(.dismiss)
        for completed in [false, true] {
            let replay = try #require(OnboardingNavigation.begin(.replay, in: defaults))
            #expect(replay.screen == .welcome)
            replay.send(.advance)
            let next = OnboardingNavigation.begin(.launch, in: defaults)
            #expect(next?.screen == (completed ? nil : .tools))
            replay.send(.skip)
            #expect(OnboardingNavigation.begin(.launch, in: defaults)?.screen == (completed ? nil : .tools))
            next?.send(.skip)
        }
    }
}
