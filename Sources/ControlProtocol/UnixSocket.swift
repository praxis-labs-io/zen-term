import Foundation

/// Connecting to, and writing on, an `AF_UNIX` stream socket.
public enum UnixSocket {
    public enum ConnectError: Error, Equatable {
        case pathTooLong
        case socket(errno: Int32)
        case connect(errno: Int32)
    }

    package struct LineReader {
        package typealias Receive = (Int32, UnsafeMutableRawPointer?, Int) -> Int

        package enum ReadError: Error, Equatable {
            case lineTooLong
            case read(errno: Int32)
        }

        private static let lineFeed = Data([0x0A])

        private let maxLength: Int
        private let receive: Receive
        private var chunk: Data
        private var unread = 0..<0
        private var pending = Data()

        package init(
            maxLength: Int, chunkSize: Int = 4096,
            receive: @escaping Receive = read
        ) {
            self.maxLength = maxLength
            self.receive = receive
            chunk = Data(count: chunkSize)
        }

        package mutating func next(from fd: Int32) throws(ReadError) -> Data? {
            while true {
                if unread.isEmpty {
                    let count = try readChunk(from: fd)
                    guard count > 0 else { return nil }
                    unread = 0..<count
                }
                let newline = chunk.range(of: Self.lineFeed, in: unread)?.lowerBound
                let end = newline ?? unread.upperBound
                guard end - unread.lowerBound <= maxLength - pending.count else { throw .lineTooLong }
                pending.append(chunk[unread.lowerBound..<end])
                if let newline {
                    unread = (newline + 1)..<unread.upperBound
                    let line = pending
                    pending = Data()
                    return line
                }
                unread = end..<end
            }
        }

        private mutating func readChunk(from fd: Int32) throws(ReadError) -> Int {
            let receive = receive
            while true {
                let (count, code) = chunk.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) in
                    let count = receive(fd, buffer.baseAddress, buffer.count)
                    return (count, count < 0 ? errno : 0)
                }
                if code == EINTR { continue }
                guard count >= 0 else { throw .read(errno: code) }
                return count
            }
        }
    }

    /// Nil when `path` does not fit `sun_path`.
    public static func address(for path: String) -> sockaddr_un? {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(path.utf8)
        let capacity = MemoryLayout.size(ofValue: addr.sun_path)
        guard pathBytes.count < capacity else { return nil }
        withUnsafeMutablePointer(to: &addr.sun_path) {
            $0.withMemoryRebound(to: UInt8.self, capacity: capacity) { dst in
                for (i, byte) in pathBytes.enumerated() { dst[i] = byte }
                dst[pathBytes.count] = 0
            }
        }
        return addr
    }

    /// Returns a connected descriptor with `SIGPIPE` off, which the caller closes. `timeout` also becomes its send
    /// timeout. On Linux a server whose queue stays full past it throws `connect` with `EAGAIN`.
    public static func connect(to path: String, within timeout: TimeInterval? = nil) throws(ConnectError) -> Int32 {
        guard var addr = address(for: path) else { throw .pathTooLong }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw .socket(errno: errno) }
        if let timeout { setTimeout(SO_SNDTIMEO, to: timeout, on: fd) }
        let connected = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connectDescriptor(fd, to: $0, length: socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else {
            let code = errno
            close(fd)
            throw .connect(errno: code)
        }
        #if canImport(Darwin)
            disableSigpipe(on: fd)
        #endif
        return fd
    }

    #if canImport(Darwin)
        /// A write to a peer that hung up then fails with `EPIPE` instead of killing the process.
        public static func disableSigpipe(on fd: Int32) {
            var on: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        }
    #endif

    /// Sets `option`, `SO_RCVTIMEO` or `SO_SNDTIMEO`, on `fd` to `seconds`, kept to the microsecond. Zero means none.
    public static func setTimeout(_ option: Int32, to seconds: TimeInterval, on fd: Int32) {
        let whole = seconds.rounded(.down)
        var timeout = timeval(
            tv_sec: time_t(whole), tv_usec: suseconds_t(((seconds - whole) * 1_000_000).rounded(.down)))
        setsockopt(fd, SOL_SOCKET, option, &timeout, socklen_t(MemoryLayout<timeval>.size))
    }

    /// Writes all of `data`. False when the peer is gone or the write fails, which never raises `SIGPIPE`.
    public static func writeAll(_ data: Data, to fd: Int32) -> Bool {
        data.withUnsafeBytes { buffer in
            guard var cursor = buffer.baseAddress else { return true }
            var remaining = buffer.count
            while remaining > 0 {
                #if canImport(Darwin)
                    let written = write(fd, cursor, remaining)
                #else
                    let written = send(fd, cursor, remaining, Int32(MSG_NOSIGNAL))
                #endif
                if written < 0, errno == EINTR { continue }
                guard written > 0 else { return false }
                cursor += written
                remaining -= written
            }
            return true
        }
    }
}

// Outside `UnixSocket`, whose `connect(to:)` hides the system call of that name.
private func connectDescriptor(_ fd: Int32, to address: UnsafePointer<sockaddr>, length: socklen_t) -> Int32 {
    connect(fd, address, length)
}
