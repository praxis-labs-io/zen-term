import ControlProtocol
import Darwin
import Foundation
import ServerKit

// Every running instance of a build holds a shared lock on its flavor's file, which the kernel drops with the process.
final class FlavorInstances {
    private let fd: Int32

    static func forCurrentFlavor() -> FlavorInstances? {
        let directory = ControlEndpoint.directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return FlavorInstances(path: lockPath(of: SocketFlavor.current, in: directory))
    }

    nonisolated static func lockPath(of flavor: String, in directory: URL) -> String {
        directory.appendingPathComponent("instances.\(flavor).lock").path
    }

    // A running instance holds its lock even after its binary is deleted, which hides it from `proc_pidpath`.
    nonisolated static func isHeld(path: String) -> Bool {
        let fd = open(path, O_RDWR | O_CLOEXEC)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        return flock(fd, LOCK_EX | LOCK_NB) != 0
    }

    // Waits out another instance's check, which holds the lock exclusively for an instant, instead of launching uncounted.
    init?(path: String) {
        fd = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return nil }
        guard flock(fd, LOCK_SH) == 0 else {
            close(fd)
            return nil
        }
    }

    deinit {
        close(fd)
    }

    // Back to shared after a granted check, or a quit the user cancels would keep a new instance from launching.
    var isOnlyInstance: Bool {
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { return false }
        flock(fd, LOCK_SH)
        return true
    }
}
