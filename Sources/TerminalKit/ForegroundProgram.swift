import Foundation
import ServerKit

/// The program in front of a terminal, read on the machine it runs on.
public struct ForegroundProgram: Equatable, Sendable {
    /// Its process group's leader on its own machine, which need not be this Mac.
    public var pid: pid_t
    /// Its name as its machine's OS has it (`node`, `vim`, `sh`), empty when unknown.
    public var name: String
    /// Its arguments, empty when its machine would not show them.
    public var argv: [String]
    /// Its working directory on its machine, or nil when unknown.
    public var cwd: URL?
    /// The terminal's own shell is in front: not a job it runs, not a `-c` wrapper.
    public var atShell: Bool
    /// It reads with canonical input and echo off, as a password prompt does.
    public var passwordInput: Bool

    public init(
        pid: pid_t, name: String = "", argv: [String] = [], cwd: URL? = nil, atShell: Bool = false,
        passwordInput: Bool = false
    ) {
        self.pid = pid
        self.name = name
        self.argv = argv
        self.cwd = cwd
        self.atShell = atShell
        self.passwordInput = passwordInput
    }

    init(_ server: TerminalForeground) {
        self.init(
            pid: server.pid, name: server.name, argv: server.argv,
            cwd: server.cwd.isEmpty ? nil : URL(fileURLWithPath: server.cwd, isDirectory: true),
            atShell: server.shell, passwordInput: server.passwordInput)
    }

    func folderChange(from last: URL?) -> URL? { cwd == last ? nil : cwd }
}
