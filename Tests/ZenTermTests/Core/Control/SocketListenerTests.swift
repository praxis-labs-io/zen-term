import ControlProtocol
import XCTest

@testable import ZenTerm

final class SocketListenerTests: XCTestCase {
    func test_socketFileIsOwnerOnly() throws {
        let path = "/tmp/zt-listener-mode-\(getpid()).sock"
        let listener = SocketListener(prefix: "test.", placement: .fixed(path), name: "Test", category: .app) {
            close($0)
        }
        XCTAssertTrue(listener.start())
        defer { listener.stop() }

        let mode = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int)
        XCTAssertEqual(mode, 0o600)
    }

    func test_createsAMissingDirectoryOwnerOnly() throws {
        let directory = "/tmp/zt-listener-dir-\(getpid())"
        try? FileManager.default.removeItem(atPath: directory)
        defer { try? FileManager.default.removeItem(atPath: directory) }
        let listener = SocketListener(
            prefix: "test.", placement: .fixed(directory + "/s.sock"), name: "Test", category: .app
        ) { close($0) }
        XCTAssertTrue(listener.start())
        defer { listener.stop() }

        let mode = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: directory)[.posixPermissions] as? Int)
        XCTAssertEqual(mode, 0o700)
    }

    func test_admitsAPeerRunningAsTheOwner() throws {
        let path = "/tmp/zt-listener-own-\(getpid()).sock"
        let accepted = expectation(description: "accepted")
        let listener = SocketListener(prefix: "test.", placement: .fixed(path), name: "Test", category: .app) { conn in
            close(conn)
            accepted.fulfill()
        }
        listener.start()
        defer { listener.stop() }

        let fd = try UnixSocket.connect(to: path)
        defer { close(fd) }
        wait(for: [accepted], timeout: 3)
    }

    func test_refusesAPeerRunningAsAnotherUser() throws {
        let path = "/tmp/zt-listener-uid-\(getpid()).sock"
        let accepted = expectation(description: "never accepted")
        accepted.isInverted = true
        let listener = SocketListener(
            prefix: "test.", placement: .fixed(path), name: "Test", category: .app, ownerUID: geteuid() &+ 1
        ) { conn in
            close(conn)
            accepted.fulfill()
        }
        listener.start()
        defer { listener.stop() }

        let fd = try UnixSocket.connect(to: path)
        defer { close(fd) }
        var timeout = timeval(tv_sec: 3, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var byte: UInt8 = 0
        XCTAssertEqual(read(fd, &byte, 1), 0, "the refused connection was not closed (errno \(errno))")
        wait(for: [accepted], timeout: 0.2)
    }

    func test_finalPathAppearsOnlyOnceListening() throws {
        let path = "/tmp/zt-listener-late-\(getpid()).sock"
        let bindingPath = SocketListener.bindingPath(prefix: "test.", beside: path)
        try FileManager.default.createDirectory(atPath: bindingPath, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(atPath: bindingPath) }
        let listener = SocketListener(prefix: "test.", placement: .fixed(path), name: "Test", category: .app) {
            close($0)
        }
        defer { listener.stop() }

        XCTAssertFalse(listener.start())
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
    }

    func test_sweep_removesOnlyBindingsWhosePidIsGone() throws {
        let dir = NSTemporaryDirectory() + "zt-listener-sweep-\(getpid())"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let sibling = "\(dir)/test.\(getppid()).bind"
        let crashed = "\(dir)/test.\(Self.unassignablePid).bind"
        for path in [sibling, crashed] {
            FileManager.default.createFile(atPath: path, contents: nil)
        }

        SocketListener.sweepStaleSockets(prefix: "test.", in: dir)

        XCTAssertTrue(FileManager.default.fileExists(atPath: sibling))
        XCTAssertFalse(FileManager.default.fileExists(atPath: crashed))
    }

    func test_aRelaunchOnTheStablePath_answersAClientHoldingTheOldPath() throws {
        let dir = try stableDirectory()
        let first = makeStableListener(in: dir)
        XCTAssertTrue(first.start())
        let held = try XCTUnwrap(first.path)
        first.stop()

        let relaunched = makeStableListener(in: dir)
        XCTAssertTrue(relaunched.start())
        defer { relaunched.stop() }

        XCTAssertEqual(relaunched.path, held)
        XCTAssertTrue(answers(held))
    }

    func test_aRelaunchAfterACrash_replacesTheDeadSocketOnTheStablePath() throws {
        let dir = try stableDirectory()
        let stable = "\(dir)/test.flavor.sock"
        try leaveDeadSocket(at: stable)
        XCTAssertFalse(answers(stable))

        let relaunched = makeStableListener(in: dir)
        XCTAssertTrue(relaunched.start())
        defer { relaunched.stop() }

        XCTAssertEqual(relaunched.path, stable)
        XCTAssertTrue(answers(stable))
    }

    func test_aSecondInstanceOfTheFlavor_takesThePidPathAndLeavesTheLiveSocket() throws {
        let dir = try stableDirectory()
        let first = makeStableListener(in: dir)
        XCTAssertTrue(first.start())
        defer { first.stop() }
        let stable = try XCTUnwrap(first.path)

        let second = makeStableListener(in: dir)
        XCTAssertTrue(second.start())
        XCTAssertEqual(second.path, "\(dir)/test.\(getpid()).sock")
        XCTAssertTrue(first.holdsFlavorPath)
        XCTAssertFalse(second.holdsFlavorPath)
        second.stop()

        XCTAssertTrue(answers(stable), "the second instance took or removed the live socket")
    }

    func test_stop_leavesASocketAnotherProcessPutInItsPlace() throws {
        let dir = try stableDirectory()
        let first = makeStableListener(in: dir)
        XCTAssertTrue(first.start())
        let stable = try XCTUnwrap(first.path)
        unlink(stable)
        let replacement = try listenWithoutAListener(at: stable)
        defer { close(replacement) }

        first.stop()

        XCTAssertTrue(answers(stable))
    }

    func test_twoInstancesClaimingADeadStablePath_endWithOneOwner() throws {
        let dir = try stableDirectory()
        let stable = "\(dir)/test.flavor.sock"
        try leaveDeadSocket(at: stable)
        let first = makeStableListener(in: dir)
        let second = makeStableListener(in: dir)

        XCTAssertTrue(first.start())
        XCTAssertTrue(second.start())
        defer {
            first.stop()
            second.stop()
        }

        XCTAssertEqual(first.path, stable)
        XCTAssertNotEqual(second.path, stable)
    }

    func test_sweep_removesADeadStableSocketAndItsLock_andKeepsALiveOne() throws {
        let dir = try stableDirectory()
        let queue = DispatchQueue(label: "com.zenterm.test-listener.sweep")
        let live = makeStableListener(in: dir, flavor: "live", queue: queue)
        XCTAssertTrue(live.start())
        defer { live.stop() }
        queue.sync {}
        let livePath = try XCTUnwrap(live.path)
        let dead = "\(dir)/test.crashed.sock"
        try leaveDeadSocket(at: dead)
        FileManager.default.createFile(atPath: SocketListener.lockPath(for: dead), contents: nil)

        SocketListener.sweepStaleSockets(prefix: "test.", in: dir)

        XCTAssertFalse(FileManager.default.fileExists(atPath: dead))
        XCTAssertFalse(FileManager.default.fileExists(atPath: SocketListener.lockPath(for: dead)))
        XCTAssertTrue(answers(livePath))
        XCTAssertTrue(FileManager.default.fileExists(atPath: SocketListener.lockPath(for: livePath)))
    }

    func test_sweep_ignoresALockThatVanishedAfterListing() throws {
        let dir = try stableDirectory()
        let replacement = "\(dir)/test.vanished.sock"
        FileManager.default.createFile(atPath: replacement, contents: nil)

        SocketListener.sweepStaleSockets(prefix: "test.", in: dir) { _ in ["test.vanished.lock"] }

        XCTAssertTrue(FileManager.default.fileExists(atPath: replacement))
        XCTAssertFalse(FileManager.default.fileExists(atPath: SocketListener.lockPath(for: replacement)))
    }

    func test_sweep_keepsAStableSocketWhoseOwnerIsStillStarting() throws {
        let dir = try stableDirectory()
        let starting = "\(dir)/test.starting.sock"
        try leaveDeadSocket(at: starting)
        let owner = open(SocketListener.lockPath(for: starting), O_RDWR | O_CREAT, 0o600)
        XCTAssertEqual(flock(owner, LOCK_EX | LOCK_NB), 0)
        defer { close(owner) }

        SocketListener.sweepStaleSockets(prefix: "test.", in: dir)

        XCTAssertTrue(FileManager.default.fileExists(atPath: starting))
    }

    private func stableDirectory() throws -> String {
        let dir = "/tmp/zt-stable-\(getpid())-\(UUID().uuidString.prefix(8))"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(atPath: dir) }
        return dir
    }

    private func makeStableListener(
        in dir: String, flavor: String = "flavor", queue: DispatchQueue? = nil,
        accept: @escaping (Int32) -> Void = { close($0) }
    ) -> SocketListener {
        let queue = queue ?? DispatchQueue(label: "com.zenterm.test-listener")
        addTeardownBlock { queue.sync {} }
        return SocketListener(
            prefix: "test.", placement: .stable(directory: dir, flavor: flavor), name: "Test", category: .app,
            queue: queue, accept: accept)
    }

    private func answers(_ path: String) -> Bool {
        guard let fd = try? UnixSocket.connect(to: path) else { return false }
        close(fd)
        return true
    }

    private func leaveDeadSocket(at path: String) throws {
        close(try listenWithoutAListener(at: path))
    }

    private func listenWithoutAListener(at path: String) throws -> Int32 {
        var addr = try XCTUnwrap(UnixSocket.address(for: path))
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        XCTAssertEqual(bound, 0)
        XCTAssertEqual(Darwin.listen(fd, 1), 0)
        return fd
    }

    private static let unassignablePid: pid_t = 99999  // xnu's PID_MAX: pids wrap one short of it
}
