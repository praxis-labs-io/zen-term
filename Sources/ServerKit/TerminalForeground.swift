import Foundation

/// What runs in a server terminal now, as zen-server reads it about twice a second.
public struct TerminalForeground: Equatable, Sendable {
    /// The foreground process group's leader, which is also the group's id.
    public let pid: Int32
    /// The program reads with canonical input and echo off, as a password prompt does.
    public let passwordInput: Bool

    public init(pid: Int32, passwordInput: Bool = false) {
        self.pid = pid
        self.passwordInput = passwordInput
    }

    init?(json: Any?) {
        guard let fields = json as? [String: Any], let pid = (fields["pid"] as? NSNumber)?.int32Value, pid > 0 else {
            return nil
        }
        self.init(pid: pid, passwordInput: (fields["password_input"] as? Bool) ?? false)
    }
}
