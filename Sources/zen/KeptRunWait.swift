import ServerKit

// How a wait on a `--keep` pane ends. Its program's exit leaves a shell there, which ends no wait, so a program that
// never reported a status leaves nothing to wait for.
enum KeptRunWait: Equatable {
    case answered(ServerWait)
    case leftAtShell

    // zen-server holds a wait to its timeout after its client hangs up, taking the caller's messages meanwhile, so
    // this waits in slices and stops between them.
    static let slice = 1

    // A shell the user opened has no command to end, so a wait there holds until the shell exits.
    static func ends(_ terminal: ServerTerminal, output: String?) -> Bool {
        output == nil && terminal.labels[ServerLabel.kept] == "true"
    }

    static func run(
        on address: String, through connection: ServerConnection, seconds: Int,
        wait: (Int) async throws -> ServerWait
    ) async throws -> KeptRunWait {
        try await run(
            seconds: seconds, isAtShell: { try await connection.terminal(address).foreground?.shell == true },
            wait: wait)
    }

    // At the shell, a wait of no seconds still answers for a program that reported a status before it ended.
    static func run(
        seconds: Int, isAtShell: () async throws -> Bool, wait: (Int) async throws -> ServerWait
    ) async throws -> KeptRunWait {
        var remaining = seconds
        while true {
            let atShell = try await isAtShell()
            let held = atShell ? 0 : min(remaining, slice)
            let answer = try await wait(held)
            remaining -= held
            if answer.reason != "timeout" { return .answered(answer) }
            if atShell { return .leftAtShell }
            if remaining <= 0 { return .answered(answer) }
        }
    }
}
