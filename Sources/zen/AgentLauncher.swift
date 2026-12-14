import Foundation

#if canImport(Darwin)
    import Darwin
#elseif canImport(Musl)
    import Musl
#elseif canImport(Glibc)
    import Glibc
#endif

enum AgentLauncher {
    static func envCommand(
        for program: String,
        arguments: [String],
        environment: [String: String],
        executable: URL? = Bundle.main.executableURL
    ) -> [String] {
        var command = ["/usr/bin/env"]
        if let executable {
            let folder = executable.resolvingSymlinksInPath().deletingLastPathComponent().path
            let path = environment["PATH"] ?? "/usr/bin:/bin"
            command.append("PATH=\(folder):\(path)")
        }
        return command + [program] + arguments
    }

    // Replaces zen so the launched agent owns the same terminal, signals and exit status.
    static func exec(
        _ program: String,
        displayName: String,
        arguments: [String],
        environment: [String: String] = ProcessInfo.processInfo.environment,
        executable: URL? = Bundle.main.executableURL
    ) throws(ZenFailure) -> Never {
        let command = envCommand(for: program, arguments: arguments, environment: environment, executable: executable)
        var argv = command.map { strdup($0) } + [nil]
        defer { for argument in argv { free(argument) } }
        #if os(Linux)
            signal(SIGPIPE, SIG_DFL)
        #endif
        _ = execv(command[0], &argv)
        let error = errno
        throw .app("Couldn't start \(displayName): \(String(cString: strerror(error))).")
    }
}
