import Foundation
import TerminalKit

// The machine a shell launch runs on: this Mac, or another by the facts its server reports.
enum ShellMachine {
    case thisMac
    case reported(MachineFacts)

    // An app bundle's cwd is `/`, and a login shell doesn't `cd` home on its own. Nil leaves it to the machine's server.
    var home: URL? {
        switch self {
        case .thisMac: ShellLaunch.defaultCWD
        case .reported(let facts): facts.home.map { URL(fileURLWithPath: $0, isDirectory: true) }
        }
    }

    // The `shell` config key is this Mac's: a path like /opt/homebrew/bin/fish does not exist on another machine.
    var shellArgv: [String] {
        switch self {
        case .thisMac:
            guard let custom = GeneralConfig.current.shell else { return [ShellLaunch.userShell, "-l", "-i"] }
            let args = GeneralConfig.current.shellArgs
            return [custom] + (args.isEmpty ? ["-l", "-i"] : args)
        case .reported(let facts):
            return [facts.shell?.first ?? "/bin/sh", "-l", "-i"]
        }
    }

    // Left unnamed, libghostty starts this Mac's login shell, which is no other machine's.
    var namesShell: Bool {
        if case .thisMac = self { return GeneralConfig.current.shell != nil }
        return true
    }
}
