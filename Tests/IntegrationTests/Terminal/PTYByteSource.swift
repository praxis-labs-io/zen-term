import Darwin
import Foundation

@testable import TerminalKit

final class PTYByteSource: ExternalTerminalIO, @unchecked Sendable {
    private let master: Int32
    private let process = Process()
    private let lock = NSLock()
    private var written = Data()
    private var answered = Data()
    private var focusChanges: [Bool] = []
    private var cells: [(width: Int, height: Int)] = []
    private var themes: [TerminalTheme] = []
    private var sizes: [(columns: Int, rows: Int)] = []
    private var output: GhosttyExternalIO?
    private var wakeRead: Int32 = -1
    private var wakeWrite: Int32 = -1
    private var readerStarted = false
    private let readerDone = DispatchSemaphore(value: 0)
    private(set) var terminations = 0

    var feed: GhosttyExternalIO? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return output
        }
        set {
            lock.lock()
            output = newValue
            lock.unlock()
        }
    }

    func surfaceTerminated(by closer: TerminalCloser) { terminations += 1 }

    init(script: String) throws {
        master = posix_openpt(O_RDWR | O_NOCTTY)
        guard master >= 0 else { throw POSIXError(.ENOTTY) }
        var wake: [Int32] = [-1, -1]
        guard grantpt(master) == 0, unlockpt(master) == 0, let name = ptsname(master), pipe(&wake) == 0 else {
            close(master)
            throw POSIXError(.ENOTTY)
        }
        wakeRead = wake[0]
        wakeWrite = wake[1]
        let slave = open(name, O_RDWR | O_NOCTTY)
        guard slave >= 0 else {
            closeDescriptors()
            throw POSIXError(.ENOTTY)
        }
        let handle = FileHandle(fileDescriptor: slave, closeOnDealloc: true)
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script]
        process.environment = ["TERM": "xterm-256color", "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        process.standardInput = handle
        process.standardOutput = handle
        process.standardError = handle
        do {
            try process.run()
        } catch {
            closeDescriptors()
            throw error
        }
    }

    func startReading() {
        let master = master
        let wakeRead = wakeRead
        let readerDone = readerDone
        readerStarted = true
        Thread.detachNewThread { [weak self] in
            defer { readerDone.signal() }
            var buffer = [UInt8](repeating: 0, count: 65536)
            var fds = [
                pollfd(fd: master, events: Int16(POLLIN), revents: 0),
                pollfd(fd: wakeRead, events: Int16(POLLIN), revents: 0),
            ]
            while poll(&fds, 2, -1) >= 0 {
                if fds[1].revents != 0 { return }
                guard fds[0].revents != 0 else { continue }
                let count = read(master, &buffer, buffer.count)
                guard count > 0, let self else { return }
                self.feed?.feed(Data(buffer[0..<count]))
            }
        }
    }

    var writes: Data {
        lock.lock()
        defer { lock.unlock() }
        return written
    }

    var resizes: [(columns: Int, rows: Int)] {
        lock.lock()
        defer { lock.unlock() }
        return sizes
    }

    var answers: Data { lock.withLock { answered } }
    var focuses: [Bool] { lock.withLock { focusChanges } }
    var cellSizes: [(width: Int, height: Int)] { lock.withLock { cells } }
    var themesSeen: [TerminalTheme] { lock.withLock { themes } }

    func surfaceWrote(_ bytes: Data) {
        lock.lock()
        written.append(bytes)
        lock.unlock()
        bytes.withUnsafeBytes { _ = write(master, $0.baseAddress, $0.count) }
    }

    func surfaceAnswered(_ bytes: Data) {
        lock.withLock { answered.append(bytes) }
        bytes.withUnsafeBytes { _ = write(master, $0.baseAddress, $0.count) }
    }

    func surfaceFocused(_ focused: Bool) {
        lock.withLock { focusChanges.append(focused) }
    }

    func surfaceThemed(_ theme: TerminalTheme) {
        lock.withLock { themes.append(theme) }
    }

    func surfaceResized(columns: Int, rows: Int, cellWidth: Int, cellHeight: Int) {
        lock.lock()
        sizes.append((columns, rows))
        cells.append((cellWidth, cellHeight))
        lock.unlock()
        var size = winsize(ws_row: UInt16(rows), ws_col: UInt16(columns), ws_xpixel: 0, ws_ypixel: 0)
        _ = ioctl(master, TIOCSWINSZ, &size)
    }

    func stop() {
        feed = nil
        if process.isRunning { process.terminate() }
        if readerStarted {
            var byte: UInt8 = 0
            _ = write(wakeWrite, &byte, 1)
            _ = readerDone.wait(timeout: .now() + 5)
        }
        closeDescriptors()
    }

    private func closeDescriptors() {
        for fd in [master, wakeRead, wakeWrite] where fd >= 0 { close(fd) }
    }
}
