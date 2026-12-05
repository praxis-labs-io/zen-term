import Darwin
import Foundation

/// Why a session's running core is not the server this endpoint's executable would start.
public enum ServerSkew: Equatable, Sendable {
    case version(running: String, bundled: String)
    /// `running` is nil when the core's executable was deleted or cannot be read.
    case executable(running: String?, bundled: String)

    /// The executable path of process `pid`, nil when it has none on disk or it cannot be read.
    public static func executable(of pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
    }

    static func between(
        _ status: ServerStatus, bundledVersion: String, bundledExecutable: URL, executableOf: (Int32) -> String?
    ) -> ServerSkew? {
        guard status.version == bundledVersion else {
            return .version(running: status.version, bundled: bundledVersion)
        }
        let bundled = realPath(bundledExecutable.path)
        let running = executableOf(status.pid)
        guard let running, realPath(running) == bundled else {
            return .executable(running: running, bundled: bundled)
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
            "it runs from \(running ?? "an executable that is gone or unreadable"), and this app bundles \(bundled)"
        }
    }
}
