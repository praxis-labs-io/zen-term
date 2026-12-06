import Darwin
import Foundation

/// Why a session's running core is not the server this endpoint's executable would start.
public enum ServerSkew: Equatable, Sendable {
    case version(running: String, bundled: String)
    /// `running` is the path macOS reports for the core's executable: nil when the executable was deleted or cannot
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

/// The device and inode of a file, which an install that replaces the file at its path changes.
public struct FileIdentity: Equatable, Sendable {
    public let device: UInt64
    public let inode: UInt64

    init(device: UInt64, inode: UInt64) {
        self.device = device
        self.inode = inode
    }

    /// The file `path` names now, following symlinks; nil when there is none or it cannot be read.
    public init?(path: String) {
        var status = stat()
        guard stat(path, &status) == 0 else { return nil }
        self.init(device: UInt64(UInt32(bitPattern: status.st_dev)), inode: status.st_ino)
    }
}

/// The executable a process runs.
public struct RunningExecutable: Equatable, Sendable {
    /// Where macOS says the executable is, which names a newer file once an install replaced it at the same path.
    /// Nil when the file was deleted or the process cannot be read.
    public let path: String?
    /// The file the process runs, deleted or not; nil when the process cannot be read.
    public let file: FileIdentity?

    init(path: String?, file: FileIdentity?) {
        self.path = path
        self.file = file
    }

    /// The executable of process `pid`.
    public init(of pid: Int32) {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let path = proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : nil
        self.init(path: path, file: Self.mappedFile(of: pid))
    }

    // The kernel maps the executable below dyld and every later mapping, so it backs the lowest file-backed region.
    private static func mappedFile(of pid: Int32) -> FileIdentity? {
        let size = Int32(MemoryLayout<proc_regionwithpathinfo>.size)
        var address: UInt64 = 0
        for _ in 0..<64 {
            var region = proc_regionwithpathinfo()
            guard proc_pidinfo(pid, PROC_PIDREGIONPATHINFO, address, &region, size) == size else { return nil }
            let file = region.prp_vip.vip_vi.vi_stat
            if file.vst_ino != 0 {
                return FileIdentity(device: UInt64(file.vst_dev), inode: file.vst_ino)
            }
            address = region.prp_prinfo.pri_address + region.prp_prinfo.pri_size
        }
        return nil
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
