import AppLog
import ControlProtocol
import Foundation
import ServerKit

final class SocketListener {
    enum Placement: Equatable {
        case fixed(String)
        case stable(directory: String, flavor: String)

        static var standard: Placement {
            .stable(directory: ControlEndpoint.directory.path, flavor: SocketFlavor.current)
        }

        func candidates(prefix: String) -> [String] {
            switch self {
            case .fixed(let path): [path]
            case .stable(let directory, let flavor):
                [flavor, String(getpid())].map { "\(directory)/\(prefix)\($0)\(ControlEndpoint.fileNameSuffix)" }
            }
        }
    }

    static func path(prefix: String) -> String {
        claimsLock.withLock { claims[prefix] } ?? Placement.standard.candidates(prefix: prefix)[0]
    }

    private static let claimsLock = NSLock()
    private static var claims: [String: String] = [:]

    // Probes a pid-named socket with a connect rather than a pid check, which pid recycling could fool.
    nonisolated static func sweepStaleSockets(
        prefix: String, in directory: String, keeping kept: Set<String> = [],
        listDirectory: (String) -> [String]? = { try? FileManager.default.contentsOfDirectory(atPath: $0) }
    ) {
        guard let names = listDirectory(directory) else { return }
        for name in names where name.hasPrefix(prefix) {
            let path = directory + "/" + name
            if kept.contains(path) { continue }
            if name.hasSuffix(lockSuffix) {
                removeIfUnowned(lockPath: path)
            } else if name.hasSuffix(ControlEndpoint.fileNameSuffix) {
                if pid(in: name, prefix: prefix, suffix: ControlEndpoint.fileNameSuffix) == getpid() { continue }
                if FileManager.default.fileExists(atPath: lockPath(for: path)) { continue }
                removeIfDead(path)
            } else if name.hasSuffix(bindingSuffix), let pid = pid(in: name, prefix: prefix, suffix: bindingSuffix),
                isGone(pid)
            {
                unlink(path)
            }
        }
    }

    // Per process, beside the final path: two instances of one flavor never bind the same file.
    nonisolated static func bindingPath(prefix: String, beside path: String) -> String {
        URL(fileURLWithPath: path).deletingLastPathComponent()
            .appendingPathComponent("\(prefix)\(getpid())\(bindingSuffix)").path
    }

    nonisolated static func lockPath(for socketPath: String) -> String {
        let suffix = ControlEndpoint.fileNameSuffix
        return (socketPath.hasSuffix(suffix) ? String(socketPath.dropLast(suffix.count)) : socketPath) + lockSuffix
    }

    // The flavor's owner holds this for its life and the kernel drops it on a crash, so whoever takes it owns the path.
    private nonisolated static func takeFlavorLock(at path: String, create: Bool = true) -> Int32? {
        let fd = create ? open(path, O_RDWR | O_CREAT | O_CLOEXEC, socketMode) : open(path, O_RDWR | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        var held = stat()
        var named = stat()
        guard flock(fd, LOCK_EX | LOCK_NB) == 0, fstat(fd, &held) == 0, lstat(path, &named) == 0,
            held.st_dev == named.st_dev, held.st_ino == named.st_ino
        else {
            close(fd)
            return nil
        }
        return fd
    }

    private nonisolated static func removeIfUnowned(lockPath: String) {
        guard let fd = takeFlavorLock(at: lockPath, create: false) else { return }
        let stem = String(lockPath.dropLast(lockSuffix.count))
        unlink(stem + ControlEndpoint.fileNameSuffix)
        unlink(lockPath)
        close(fd)
    }

    private nonisolated static func pid(in name: String, prefix: String, suffix: String) -> pid_t? {
        pid_t(name.dropFirst(prefix.count).dropLast(suffix.count))
    }

    // A recycled pid only keeps a crashed instance's half-bound file around, never removes a live one's.
    private nonisolated static func isGone(_ pid: pid_t) -> Bool {
        kill(pid, 0) != 0 && errno == ESRCH
    }

    private nonisolated static func removeIfDead(_ path: String) {
        guard let probed = FileID(at: path), !hasListener(at: path), FileID(at: path) == probed else { return }
        unlink(path)
    }

    // Answers live when the probe cannot run, so the sweep never deletes a file it did not check.
    private nonisolated static func hasListener(at path: String) -> Bool {
        do {
            close(try UnixSocket.connect(to: path))
            return true
        } catch .connect {
            return false
        } catch {
            return true
        }
    }

    private nonisolated struct FileID: Equatable {
        let device: dev_t
        let inode: ino_t

        init?(at path: String) {
            var info = stat()
            guard lstat(path, &info) == 0 else { return nil }
            device = info.st_dev
            inode = info.st_ino
        }
    }

    private enum Claim {
        case listening(Int32, FileID)
        case heldByAnother
        case failed
    }

    // The final name only ever exists while something listens on it, so a sibling's sweep never sees it refuse.
    private nonisolated static let bindingSuffix = ".bind"
    private nonisolated static let lockSuffix = ".lock"
    private nonisolated static let socketMode: mode_t = 0o600
    private static let directoryMode = 0o700

    private let prefix: String
    private let placement: Placement
    private let name: String
    private let category: LogCategory
    private let ownerUID: uid_t
    private nonisolated let accept: (Int32) -> Void
    private let queue: DispatchQueue
    private var acceptSource: DispatchSourceRead?
    private(set) var path: String?
    private var ownedFile: FileID?
    private var flavorLock: Int32?

    var holdsFlavorPath: Bool { flavorLock != nil }

    init(
        prefix: String, placement: Placement = .standard, name: String, category: LogCategory,
        ownerUID: uid_t = geteuid(), queue: DispatchQueue? = nil, accept: @escaping (Int32) -> Void
    ) {
        self.prefix = prefix
        self.placement = placement
        self.name = name
        self.category = category
        self.ownerUID = ownerUID
        self.accept = accept
        self.queue = queue ?? DispatchQueue(label: "com.zenterm.\(name)-listener")
    }

    @discardableResult
    func start() -> Bool {
        stop()
        let candidates = placement.candidates(prefix: prefix)
        let directory = URL(fileURLWithPath: candidates[0]).deletingLastPathComponent()
        try? FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true,
            attributes: [.posixPermissions: Self.directoryMode])

        if case .stable = placement {
            let prefix = prefix
            let kept = Set(candidates + [Self.lockPath(for: candidates[0])])
            queue.async { Self.sweepStaleSockets(prefix: prefix, in: directory.path, keeping: kept) }
        }

        for (index, candidate) in candidates.enumerated() {
            var lock: Int32?
            if case .stable = placement, index == 0 {
                guard let taken = Self.takeFlavorLock(at: Self.lockPath(for: candidate)) else { continue }
                lock = taken
            }
            switch claim(candidate, owningTheName: lock != nil) {
            case .listening(let fd, let file):
                acceptConnections(on: fd)
                path = candidate
                ownedFile = file
                flavorLock = lock
                recordClaim(candidate)
                return true
            case .heldByAnother, .failed:
                lock.map { _ = close($0) }
            }
        }
        recordClaim(candidates[candidates.count - 1])
        return false
    }

    func stop() {
        acceptSource?.cancel()
        acceptSource = nil
        if let path, let ownedFile, FileID(at: path) == ownedFile { unlink(path) }
        if let flavorLock, let path {
            unlink(Self.lockPath(for: path))
            close(flavorLock)
        }
        path = nil
        ownedFile = nil
        flavorLock = nil
    }

    private func recordClaim(_ path: String) {
        guard placement == .standard else { return }
        let prefix = prefix
        Self.claimsLock.withLock { Self.claims[prefix] = path }
    }

    // RENAME_EXCL refuses a live file atomically; a name whose flavor lock this process holds has no other owner.
    private func claim(_ path: String, owningTheName: Bool) -> Claim {
        let bindingPath = Self.bindingPath(prefix: prefix, beside: path)
        unlink(bindingPath)

        guard UnixSocket.address(for: path) != nil, var addr = UnixSocket.address(for: bindingPath) else {
            Log.warning("\(name): socket path too long for sun_path: \(path), listener disabled", category: category)
            return .failed
        }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            Log.warning("\(name): socket() failed (\(errnoText())), listener disabled", category: category)
            return .failed
        }
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, chmod(bindingPath, Self.socketMode) == 0, listen(fd, 8) == 0,
            let file = FileID(at: bindingPath)
        else {
            return abandon(fd, bindingPath: bindingPath, path: path)
        }
        if owningTheName {
            guard rename(bindingPath, path) == 0 else { return abandon(fd, bindingPath: bindingPath, path: path) }
            return .listening(fd, file)
        }
        if renamex_np(bindingPath, path, UInt32(RENAME_EXCL)) == 0 { return .listening(fd, file) }
        guard errno == EEXIST else { return abandon(fd, bindingPath: bindingPath, path: path) }
        if Self.hasListener(at: path) {
            close(fd)
            unlink(bindingPath)
            return .heldByAnother
        }
        guard rename(bindingPath, path) == 0 else { return abandon(fd, bindingPath: bindingPath, path: path) }
        return .listening(fd, file)
    }

    private func abandon(_ fd: Int32, bindingPath: String, path: String) -> Claim {
        Log.warning("\(name): bind/listen on \(path) failed (\(errnoText())), listener disabled", category: category)
        close(fd)
        unlink(bindingPath)
        return .failed
    }

    private func acceptConnections(on fd: Int32) {
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in self?.acceptOne(listenFD: fd) }
        source.setCancelHandler { close(fd) }
        source.resume()
        acceptSource = source
    }

    private nonisolated func acceptOne(listenFD: Int32) {
        let conn = Darwin.accept(listenFD, nil, nil)
        guard conn >= 0 else { return }
        var uid: uid_t = 0
        var gid: gid_t = 0
        guard getpeereid(conn, &uid, &gid) == 0, uid == ownerUID else {
            Log.warning("\(name): refused a connection from uid \(uid)", category: category)
            close(conn)
            return
        }
        UnixSocket.disableSigpipe(on: conn)
        accept(conn)
    }

    private func errnoText() -> String {
        let code = errno
        var message = [CChar](repeating: 0, count: 256)
        strerror_r(code, &message, message.count)
        return "errno \(code): \(String(cString: message))"
    }

    isolated deinit { stop() }
}
