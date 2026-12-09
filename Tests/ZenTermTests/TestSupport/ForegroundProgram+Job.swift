import ControlProtocol
import TerminalKit

@testable import ZenTerm

// A foreground as a server reports it, for a pid no process on this Mac holds.
extension ForegroundProgram {
    static func job(_ argv: String...) -> ForegroundProgram {
        ForegroundProgram(pid: 99_999, name: argv.first.flatMap(ProcessArguments.programName(from:)) ?? "", argv: argv)
    }

    static let shell = ForegroundProgram(pid: 99_998, name: "zsh", argv: ["-zsh"], atShell: true)
}
