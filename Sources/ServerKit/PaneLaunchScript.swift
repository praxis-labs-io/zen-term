import Foundation

/// The login shell argv that starts a pane's shell or runs a pane's command, titled, with its exit marked.
public enum PaneLaunchScript {
    /// The argv that starts `shell` as a login shell, running `script` when given. csh and tcsh refuse `-l` with any
    /// other flag, so their script reads the login files itself, in a login's order.
    public static func loginArgv(_ shell: String, running script: String? = nil) -> [String] {
        let csh = isCsh(shell)
        guard let script else { return [shell, "-l"] + (csh ? [] : ["-i"]) }
        return csh ? [shell, "-f", "-c", cshLogin + script] : [shell, "-l", "-i", "-c", script]
    }

    /// The argv that runs `script(shell)` in a login shell of `shell`, the program that reads the script: `shellArgv[0]`
    /// when it reads sh, fish or csh syntax, else /bin/sh. For `unreportedLoginShell`, a script for csh, one for fish
    /// and one for sh, picked by `$SHELL` there.
    public static func loginArgv(in shellArgv: [String], running script: (_ shell: String) -> String) -> [String] {
        guard shellArgv == unreportedLoginShell else {
            let reader = scriptReader(for: shellArgv[0])
            return loginArgv(reader, running: script(reader))
        }
        let csh = loginArgv("csh", running: script("csh"))
        let fish = loginArgv("fish", running: script("fish"))
        let other = loginArgv("sh", running: script("sh"))
        return [
            "/bin/sh", "-c", byAccountShell(csh: arguments(csh), fish: arguments(fish), other: arguments(other)),
        ]
    }

    // Any other shell, such as nu or elvish, may reject a script in these syntaxes, so /bin/sh reads its script.
    private static let posixShells = ["bash", "zsh", "sh", "dash", "ksh"]
    private static let scriptShells = Set(posixShells + ["fish", "csh", "tcsh"])

    private static func scriptReader(for shell: String) -> String {
        scriptShells.contains(URL(fileURLWithPath: shell).lastPathComponent) ? shell : "/bin/sh"
    }

    // A script for sh goes to `$SHELL` only when that shell reads sh, else to /bin/sh, as `scriptReader` picks.
    private static func byAccountShell(csh: String, fish: String, other: String) -> String {
        #"case "${SHELL##*/}" in csh|tcsh) exec "$SHELL" "# + csh + #";; fish) exec "$SHELL" "# + fish + ";; "
            + posixShells.joined(separator: "|") + #") __zen_sh=$SHELL;; *) __zen_sh=/bin/sh;; esac; exec "$__zen_sh" "#
            + other
    }

    private static func arguments(_ argv: [String]) -> String {
        (argv.dropFirst().dropLast() + [singleQuoted(argv.last ?? "", for: "/bin/sh")]).joined(separator: " ")
    }

    /// The login shell of a machine whose server reports none: the account's own, which `$SHELL` names there.
    public static let unreportedLoginShell = [
        "/bin/sh", "-c",
        bySHELL(
            csh: loginArgv("csh").dropFirst().joined(separator: " "),
            other: loginArgv("sh").dropFirst().joined(separator: " ")),
    ]

    // An sh script that runs `$SHELL` with the arguments `csh` for csh and tcsh, else `other`, or /bin/sh when it is unset.
    private static func bySHELL(csh: String, other: String) -> String {
        #"case "${SHELL##*/}" in csh|tcsh) exec "$SHELL" "# + csh + #";; *) exec "${SHELL:-/bin/sh}" "# + other
            + ";; esac"
    }

    /// True when `shell`'s program is csh or tcsh.
    public static func isCsh(_ shell: String) -> Bool {
        ["csh", "tcsh"].contains(URL(fileURLWithPath: shell).lastPathComponent)
    }

    // `loginsh` is what a `.login` tests for a login, and csh expands a line's aliases before the line runs.
    private static let cshLogin = """
        set loginsh
        if ( -r /etc/csh.cshrc ) source /etc/csh.cshrc
        if ( -r /etc/csh.login ) source /etc/csh.login
        if ( $?tcsh && -r ~/.tcshrc ) then
        source ~/.tcshrc
        else if ( -r ~/.cshrc ) then
        source ~/.cshrc
        endif
        if ( -r ~/.login ) source ~/.login

        """

    /// The argv that runs `command` in a login shell of `shellArgv`, as `loginArgv(in:running:)` picks it, titled with
    /// it, then `exec`s `shellArgv` with its shell integration unless `closesOnExit`. Either flag reports the command's exit status as an OSC 133
    /// mark. `shellArgv` must not be empty.
    public static func argv(running command: String, in shellArgv: [String], closesOnExit: Bool, marksExit: Bool)
        -> [String]
    {
        loginArgv(in: shellArgv) { sh in
            let tail = closesOnExit ? "" : ShellIntegrationLaunch.reexec(shellArgv) { shellWord($0, for: sh) }
            let title = titling(command, for: sh)
            if !(closesOnExit || marksExit) {
                return "\(title)\(command); \(tail)"
            } else if let hook = exitHook(for: sh) {
                return "\(title)\(onceMark)\(hook)\(commandStart)\(command)\n__zen_mark $?; \(tail)"
            }
            return "\(title)\(commandStart)\(command); \(commandFinish(for: sh))\(tail)"
        }
    }

    // A `-c` shell runs no preexec hook, so nothing titles the pane while the command runs.
    private static func titling(_ command: String, for shell: String) -> String {
        let title = String(
            command.unicodeScalars.map { $0.properties.generalCategory == .control ? " " : Character($0) })
        return "printf '\\033]2;%s\\007' \(singleQuoted(cutToTitleLimit(title), for: shell)); "
    }

    // libghostty ignores an OSC 2 title of 256 bytes or more, which a command with an absolute path easily reaches.
    private static let titleByteLimit = 255

    private static func cutToTitleLimit(_ title: String) -> String {
        guard title.utf8.count > titleByteLimit else { return title }
        let ellipsis = "\u{2026}"
        let budget = titleByteLimit - ellipsis.utf8.count
        var fitted = ""
        var bytes = 0
        for character in title {
            bytes += character.utf8.count
            guard bytes <= budget else { break }
            fitted.append(character)
        }
        return fitted + ellipsis
    }

    private static func shellWord(_ word: String, for shell: String) -> String {
        let plain =
            !word.isEmpty && word.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_./=:,+@%".contains($0)) }
        return plain ? word : singleQuoted(word, for: shell)
    }

    /// `text` as one single-quoted word in `shell`'s syntax. fish reads `\\` and `\'` as escapes inside single quotes,
    /// where a POSIX shell takes every byte literally.
    public static func singleQuoted(_ text: String, for shell: String) -> String {
        guard URL(fileURLWithPath: shell).lastPathComponent == "fish" else {
            return "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }
        let escaped = text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'")
        return "'" + escaped + "'"
    }

    // A `-c` shell runs no prompt hook, so the program's own exit reports no OSC 133 mark of its own.
    private static let commandStart = "printf '\\033]133;C\\007'; "

    private static func commandFinish(for shell: String) -> String {
        let status = URL(fileURLWithPath: shell).lastPathComponent == "fish" || isCsh(shell) ? "$status" : "$?"
        return "printf '\\033]133;D;%d\\007' \(status); "
    }

    // Both the inline mark and the exit hook call it, and only the first prints.
    private static let onceMark =
        "__zen_mark() { [ -n \"${__zen_marked-}\" ] || { __zen_marked=1; printf '\\033]133;D;%d\\007' \"$1\"; }; "
        + "return \"$1\"; }; "

    // A builtin `exit` skips the inline mark, so a POSIX shell also marks on exit, chained onto any EXIT trap the rc set.
    private static func exitHook(for shell: String) -> String? {
        let chainedTrap = "trap '__zen_mark $?; eval \"$__zen_prev\"' EXIT; "
        let bashChain = "eval \"set -- $(trap -p EXIT)\"; __zen_prev=${3-}; set --; \(chainedTrap)"
        switch URL(fileURLWithPath: shell).lastPathComponent {
        case "zsh": return "__zen_exit_mark() { __zen_mark $?; }; zshexit_functions+=(__zen_exit_mark); "
        case "bash": return bashChain
        case "sh": return "if [ -n \"${BASH_VERSION-}\" ]; then \(bashChain)fi; "
        case "ksh": return "__zen_prev=$(trap -p EXIT); \(chainedTrap)"
        case "dash": return ""
        default: return nil
        }
    }
}
