import Foundation

/// What runs in a server terminal now, as zen-server reads it about twice a second on the terminal's machine.
public struct TerminalForeground: Equatable, Sendable {
    /// The foreground process group's leader on the terminal's machine, which is also the group's id.
    public let pid: Int32
    /// The program's name as its machine's OS has it (`node`, `vim`, `sh`).
    public let name: String
    /// Its arguments, empty when its machine would not show them.
    public let argv: [String]
    /// Its working directory on its machine, empty when unknown.
    public let cwd: String
    /// The terminal's own shell is in front: not a job it runs, not a `-c` wrapper.
    public let shell: Bool
    /// The program reads with canonical input and echo off, as a password prompt does.
    public let passwordInput: Bool

    public init(
        pid: Int32, name: String = "", argv: [String] = [], cwd: String = "", shell: Bool = false,
        passwordInput: Bool = false
    ) {
        self.pid = pid
        self.name = name
        self.argv = argv
        self.cwd = cwd
        self.shell = shell
        self.passwordInput = passwordInput
    }

    init?(json: Any?) {
        guard let fields = json as? [String: Any], let pid = (fields["pid"] as? NSNumber)?.int32Value, pid > 0 else {
            return nil
        }
        self.init(
            pid: pid, name: (fields["name"] as? String) ?? "", argv: (fields["argv"] as? [String]) ?? [],
            cwd: (fields["cwd"] as? String) ?? "", shell: (fields["shell"] as? Bool) ?? false,
            passwordInput: (fields["password_input"] as? Bool) ?? false)
    }
}

extension TerminalForeground: Decodable {
    private enum CodingKeys: String, CodingKey {
        case pid, name, argv, cwd, shell
        case passwordInput = "password_input"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            pid: try c.decode(Int32.self, forKey: .pid), name: try c.decodeIfPresent(String.self, forKey: .name) ?? "",
            argv: try c.decodeIfPresent([String].self, forKey: .argv) ?? [],
            cwd: try c.decodeIfPresent(String.self, forKey: .cwd) ?? "",
            shell: try c.decodeIfPresent(Bool.self, forKey: .shell) ?? false,
            passwordInput: try c.decodeIfPresent(Bool.self, forKey: .passwordInput) ?? false)
    }
}
