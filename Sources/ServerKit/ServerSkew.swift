import Foundation

#if canImport(Darwin)
    import Darwin
#elseif canImport(Musl)
    import Musl
#elseif canImport(Glibc)
    import Glibc
#endif

/// Why a session's running core is not the server this endpoint's executable would start.
public enum ServerSkew: Equatable, Sendable {
    case version(running: String, bundled: String)
    /// `running` is the path the kernel reports for the core's executable: nil when the executable was deleted or cannot
    /// be read, and `bundled` when an install replaced the file there.
    case executable(running: String?, bundled: String)

    static func between(
        _ status: ServerStatus, bundledVersion: String, bundledExecutable: URL,
        executableOf: (Int32) -> RunningExecutable
    ) -> ServerSkew? {
        guard status.version == bundledVersion else {
            return .version(running: status.version, bundled: bundledVersion)
        }
        let running = executableOf(status.pid)
        guard let file = running.file else {
            return .executable(running: nil, bundled: realPath(bundledExecutable.path))
        }
        guard file == FileIdentity(path: bundledExecutable.path) else {
            return .executable(running: running.path, bundled: realPath(bundledExecutable.path))
        }
        return nil
    }

    // Foundation's symlink resolution drops `/private`, which `proc_pidpath` keeps.
    private static func realPath(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}

extension ServerSkew: CustomStringConvertible {
    public var description: String {
        switch self {
        case .version(let running, let bundled):
            "it runs version \(running), and this app bundles \(bundled)"
        case .executable(let running, let bundled):
            if running == bundled {
                "it runs the file an install replaced at \(bundled)"
            } else {
                "it runs from \(running ?? "an executable that is gone or unreadable"), and this app bundles \(bundled)"
            }
        }
    }
}
