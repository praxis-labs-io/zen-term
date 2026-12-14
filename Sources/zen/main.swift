import Foundation

// Linux has no per-descriptor F_SETNOSIGPIPE, so a write to a server link that hung up would end zen there.
#if os(Linux)
    signal(SIGPIPE, SIG_IGN)
#endif

let arguments = CommandLine.arguments
let environment = ProcessInfo.processInfo.environment
if Askpass.runs(arguments: arguments, environment: environment) {
    exit(Askpass.exitCode(prompt: arguments[1], environment: environment))
}
exit(await Zen.exitCode(running: Array(arguments.dropFirst())))
