import ServerKit

// How a wait on a `--keep` pane ends. Its program's exit leaves a shell there, which ends no wait, so a program that
// never reported a status leaves nothing to wait for.
enum KeptRunWait: Equatable {
    case answered(ServerWait)
    case leftAtShell

    enum Front {
        case shell
        // Its status ends a wait, even when it exits to the shell.
        case reporting
        case unreported
    }

    // zen-server holds a wait to its timeout after its client hangs up, taking the caller's messages meanwhile, so
    // this waits in slices and stops between them. A slice outlasts the half second between the server's reads of
    // what is in front.
    static let slice = 1

    // A shell the user opened has no command to end, so a wait there holds until the shell exits.
    static func ends(_ terminal: ServerTerminal, output: String?) -> Bool {
        output == nil && terminal.labels[ServerLabel.kept] == "true"
    }

    static func front(of terminal: ServerTerminal) -> Front {
        if terminal.foreground?.shell == true { return .shell }
        return terminal.status == nil ? .unreported : .reporting
    }

    // A read that fails, as over a dropped line to another machine, leaves the wait itself to retry or fail.
    static func run(
        on address: String, through connection: ServerConnection, seconds: Int,
        wait: (Int) async throws -> ServerWait
    ) async throws -> KeptRunWait {
        try await run(
            seconds: seconds,
            front: { (try? await connection.terminal(address)).map(front) ?? .unreported }, wait: wait)
    }

    // One sighting of the shell may be from before a command just sent to it, so it takes two, a slice apart.
    static func run(
        seconds: Int, now: () -> ContinuousClock.Instant = { .now }, front: () async throws -> Front,
        wait: (Int) async throws -> ServerWait
    ) async throws -> KeptRunWait {
        let deadline = now() + .seconds(seconds)
        var remaining = seconds
        var wasAtShell = false
        while true {
            let front = try await front()
            if front == .shell, wasAtShell { return .leftAtShell }
            wasAtShell = front == .shell
            let answer = try await wait(front == .reporting ? remaining : min(remaining, slice))
            if answer.reason != "timeout" { return .answered(answer) }
            let left = now().duration(to: deadline)
            if left <= .zero { return .answered(answer) }
            remaining = Int((left / .seconds(1)).rounded(.up))
        }
    }
}
