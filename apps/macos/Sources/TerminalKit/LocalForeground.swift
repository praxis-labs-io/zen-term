import Darwin
import Foundation
internal import GhosttyKit

// A direct pane's foreground, read from this Mac's process table with calls cheap enough for the main thread.
enum LocalForeground {
    struct Processes: Sendable {
        var session: @Sendable (pid_t) -> pid_t
        var parent: @Sendable (pid_t) -> pid_t?
        var command: @Sendable (pid_t) -> String?
    }

    nonisolated static let system = Processes(
        session: { getsid($0) }, parent: { info(of: $0)?.kp_eproc.e_ppid }, command: { command(of: $0) })

    static func read(_ surface: ghostty_surface_t, passwordInput: Bool) -> ForegroundProgram? {
        group(of: surface).map { read(group: $0, passwordInput: passwordInput) }
    }

    static func interrupt(_ surface: ghostty_surface_t) -> Bool {
        group(of: surface).map { killpg($0, SIGINT) == 0 } ?? false
    }

    static func session(of surface: ghostty_surface_t) -> pid_t? {
        group(of: surface).flatMap { getpgid($0) == $0 ? getsid($0) : nil }.flatMap { $0 > 1 ? $0 : nil }
    }

    // libghostty answers 0 when the pty cannot say.
    private static func group(of surface: ghostty_surface_t) -> pid_t? {
        let group = ghostty_surface_foreground_pid(surface)
        return group > 0 && group <= UInt64(pid_t.max) ? pid_t(group) : nil
    }

    nonisolated static func read(group: pid_t, passwordInput: Bool) -> ForegroundProgram {
        ForegroundProgram(
            pid: group, name: command(of: group) ?? "", argv: arguments(of: group) ?? [],
            cwd: directory(of: group), atShell: isShell(group), passwordInput: passwordInput)
    }

    // A pane's shell leads its session, or is the child of the `login` that does; a job it runs is neither.
    nonisolated static func isShell(_ group: pid_t, in processes: Processes = system) -> Bool {
        let session = processes.session(group)
        guard session > 0 else { return false }
        if session == group { return true }
        return processes.parent(group) == session && processes.command(session) == "login"
    }

    // KERN_PROCARGS2: argc, then the executable path, then argv, each NUL-terminated.
    nonisolated static func arguments(of pid: pid_t) -> [String]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        var raw = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &raw, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        let argc = raw.prefix(MemoryLayout<Int32>.size).withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        let fields = raw.prefix(size).dropFirst(MemoryLayout<Int32>.size).split(separator: 0)
        guard argc > 0, fields.count > 1 else { return nil }
        return fields.dropFirst().prefix(Int(argc)).map { String(decoding: $0, as: UTF8.self) }
    }

    nonisolated static func directory(of pid: pid_t) -> URL? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: &info.pvi_cdir.vip_path) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
        return path.isEmpty ? nil : URL(fileURLWithPath: path, isDirectory: true)
    }

    private nonisolated static func info(of pid: pid_t) -> kinfo_proc? {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info
    }

    // `p_comm`, since a root-owned process's arguments (`login`, `sudo`) are not readable by the app.
    private nonisolated static func command(of pid: pid_t) -> String? {
        guard var info = info(of: pid) else { return nil }
        let name = withUnsafeBytes(of: &info.kp_proc.p_comm) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
        return name.isEmpty ? nil : name
    }
}
