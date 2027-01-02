import AgentSetup
import Foundation
import ServerKit
import ZenTermCore

struct OnboardingLesson: Equatable {
    static let workspaceName = "ZenTerm Lesson"

    let agent: ManagedAgent

    // By path, because an older zen that comes first on the user's PATH has no `lesson` command.
    func program(zen: URL, shell: String) -> PaneProgram {
        PaneProgram(command: "\(singleQuoted(text: zen.path, shell: shell)) lesson \(agent.rawValue)")
    }
}
