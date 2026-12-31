import AgentSetup
import Foundation
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct OnboardingLessonTests {
    private static let chosen = URL(fileURLWithPath: "/test/chosen", isDirectory: true)
    private static let lesson = OnboardingWorkspaceSetup.Launch.lesson(OnboardingLesson(agent: .pi))

    @Test(arguments: ManagedAgent.allCases)
    func runsTheAppsOwnZenAndLeavesTheAddressToIt(agent: ManagedAgent) {
        let zen = URL(fileURLWithPath: "/Applications/ZenTerm Dev.app/Contents/MacOS/zen")
        let program = OnboardingLesson(agent: agent).program(zen: zen, shell: "/bin/zsh")
        #expect(
            program.command == "'/Applications/ZenTerm Dev.app/Contents/MacOS/zen' lesson \(agent.rawValue)")
    }

    @Test func aLessonThatCannotStartKeepsTheChosenFoldersAndCanStartAgain() {
        var answers = [true, false]
        var launches: [OnboardingWorkspaceSetup.Launch] = []
        let setup = OnboardingWorkspaceSetup(
            folders: [Self.chosen],
            access: .init(
                validate: { folders, done in done(Set(folders)) },
                commit: { _, _, _ in
                    Issue.record("The lesson used the finish without an agent")
                    return false
                },
                start: { launch, folders, existing, _ in
                    launches.append(launch)
                    #expect(folders == [Self.chosen])
                    #expect(existing == [Self.chosen])
                    return answers.removeLast()
                }))
        var outcomes: [String] = []
        for _ in 1...2 {
            setup.start(Self.lesson, then: { outcomes.append("started") }, refused: { outcomes.append("refused") })
            #expect(!setup.isFinishing)
            #expect(setup.folders == [Self.chosen])
        }
        #expect(outcomes == ["refused", "started"])
        #expect(launches == [Self.lesson, Self.lesson])
    }
}
