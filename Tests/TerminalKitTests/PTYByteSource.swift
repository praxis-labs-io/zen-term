import Darwin
import Foundation

@testable import TerminalKit

final class PTYByteSource: ExternalTerminalIO, @unchecked Sendable {
    private let master: Int32
    private let process = Process()
    private let lock = NSLock()
    private var written = Data()
    private var sizes: [(columns: Int, rows: Int)] = []
    private var output: GhosttyExternalIO?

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

    init(script: String) throws {
        master = posix_openpt(O_RDWR | O_NOCTTY)
        guard master >= 0, grantpt(master) == 0, unlockpt(master) == 0, let name = ptsname(master) else {
            throw POSIXError(.ENOTTY)
        }
        let slave = open(name, O_RDWR | O_NOCTTY)
        guard slave >= 0 else { throw POSIXError(.ENOTTY) }
        let handle = FileHandle(fileDescriptor: slave, closeOnDealloc: true)
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script]
        process.environment = ["TERM": "xterm-256color", "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        process.standardInput = handle
        process.standardOutput = handle
        process.standardError = handle
        try process.run()
    }

    func startReading() {
        let master = master
        Thread.detachNewThread { [weak self] in
            var buffer = [UInt8](repeating: 0, count: 65536)
            while true {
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

    func surfaceWrote(_ bytes: Data) {
        lock.lock()
        written.append(bytes)
        lock.unlock()
        bytes.withUnsafeBytes { _ = write(master, $0.baseAddress, $0.count) }
    }

    func surfaceResized(columns: Int, rows: Int) {
        lock.lock()
        sizes.append((columns, rows))
        lock.unlock()
        var size = winsize(ws_row: UInt16(rows), ws_col: UInt16(columns), ws_xpixel: 0, ws_ypixel: 0)
        _ = ioctl(master, TIOCSWINSZ, &size)
    }

    func stop() {
        feed = nil
        tcflush(master, TCIOFLUSH)
        if process.isRunning { process.terminate() }
        let master = master
        Thread.detachNewThread { close(master) }
    }
}
