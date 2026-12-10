import Foundation

/// The `shell` and `shell-args` config keys, which pick the shell a pane starts on the machine whose config holds them.
public struct ConfiguredShell: Equatable, Sendable {
    public static let shellKey = "shell"
    public static let argumentsKey = "shell-args"

    /// The shell's path. Nil: the account's own shell.
    public var program: String?
    public var arguments: [String]

    public init(program: String? = nil, arguments: [String] = []) {
        self.program = program
        self.arguments = arguments
    }

    /// Takes `value` when `key` is one of these keys. False for any other key, which it leaves alone.
    public mutating func take(_ key: String, _ value: String) -> Bool {
        switch key {
        case Self.shellKey:
            if !value.isEmpty { program = value }
        case Self.argumentsKey:
            arguments = value.split(whereSeparator: \.isWhitespace).map(String.init)
        default:
            return false
        }
        return true
    }

    /// The argv a pane's shell starts with: the program with its arguments, else a login shell of the program, else
    /// of `accountShell`.
    public func argv(accountShell: String) -> [String] {
        guard let program else { return PaneLaunchScript.loginArgv(accountShell) }
        return arguments.isEmpty ? PaneLaunchScript.loginArgv(program) : [program] + arguments
    }

    /// The shell the config file at `url` names. A missing or unreadable file names none.
    public static func read(_ url: URL) -> ConfiguredShell {
        var shell = ConfiguredShell()
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return shell }
        for case (let key, let value)? in text.split(whereSeparator: \.isNewline).map({ ConfigText.entry(String($0)) })
        {
            _ = shell.take(key, value)
        }
        return shell
    }

}
