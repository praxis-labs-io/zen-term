import Foundation
import TerminalKit
import ZenTermCore

// The core compares scalars, and a Mac folder can spell in two an accent its title spells in one, so facts are composed.
extension TerminalFacts {
    init(title: String?, directory: URL?, foreground: ForegroundProgram?, agent: AgentFacts?) {
        self.init(
            title: title?.precomposedStringWithCanonicalMapping,
            directory: directory?.path.precomposedStringWithCanonicalMapping,
            foreground: foreground.map { ForegroundFacts($0) },
            agent: agent.map {
                AgentFacts(
                    names: $0.names.map(\.precomposedStringWithCanonicalMapping),
                    restingTitle: $0.restingTitle?.precomposedStringWithCanonicalMapping)
            })
    }
}

extension ForegroundFacts {
    init(_ program: ForegroundProgram) {
        self.init(
            name: program.name.precomposedStringWithCanonicalMapping,
            argv: program.argv.map(\.precomposedStringWithCanonicalMapping), atShell: program.atShell)
    }
}
