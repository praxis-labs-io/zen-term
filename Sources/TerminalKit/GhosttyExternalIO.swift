import Foundation
internal import GhosttyKit

/// Feeds program output into a surface started on the external backend, from any thread.
public final class GhosttyExternalIO: @unchecked Sendable {
    private let lock = NSLock()
    private var surfacePtr: ghostty_surface_t?
    private weak var host: ExternalTerminalIO?
    private var isEnded = false
    // Its own lock, since the write callback comes on the IO thread while `feed` can hold `lock`.
    private let writeLock = NSLock()
    private var wrote = false

    var hasWritten: Bool { writeLock.withLock { wrote } }

    init(host: ExternalTerminalIO) {
        self.host = host
    }

    public func feed(_ bytes: Data) {
        lock.lock()
        defer { lock.unlock() }
        guard let surfacePtr else { return }
        bytes.withUnsafeBytes { buf in
            guard let base = buf.baseAddress, !buf.isEmpty else { return }
            ghostty_surface_external_output(surfacePtr, base.assumingMemoryBound(to: UInt8.self), buf.count)
        }
    }

    func attach(_ surface: ghostty_surface_t) {
        lock.lock()
        surfacePtr = surface
        lock.unlock()
    }

    func detach() {
        lock.lock()
        surfacePtr = nil
        lock.unlock()
    }

    func end() {
        let ending: ExternalTerminalIO? = lock.withLock {
            surfacePtr = nil
            defer { isEnded = true }
            return isEnded ? nil : host
        }
        guard let ending else { return }
        if Thread.isMainThread { return ending.surfaceTerminated() }
        DispatchQueue.main.async { ending.surfaceTerminated() }
    }

    func interrupt(_ done: @escaping (Bool) -> Void) {
        guard let host = lock.withLock({ isEnded ? nil : self.host }) else { return done(false) }
        host.surfaceInterrupted(done)
    }

    func themed(_ theme: TerminalTheme) {
        let host = lock.withLock { isEnded ? nil : self.host }
        host?.surfaceThemed(theme)
    }

    func withCallbacks<T>(_ body: (UnsafePointer<ghostty_external_io_s>) -> T) -> T {
        var callbacks = ghostty_external_io_s(
            userdata: Unmanaged.passUnretained(self).toOpaque(),
            write: { userdata, bytes, count in
                guard let userdata, let bytes else { return }
                let io = Unmanaged<GhosttyExternalIO>.fromOpaque(userdata).takeUnretainedValue()
                io.writeLock.withLock { io.wrote = true }
                io.host?.surfaceWrote(Data(bytes: bytes, count: count))
            },
            automatic: { userdata, bytes, count in
                guard let userdata, let bytes else { return }
                let io = Unmanaged<GhosttyExternalIO>.fromOpaque(userdata).takeUnretainedValue()
                io.host?.surfaceAnswered(Data(bytes: bytes, count: count))
            },
            resize: { userdata, columns, rows, cellWidth, cellHeight in
                guard let userdata else { return }
                let io = Unmanaged<GhosttyExternalIO>.fromOpaque(userdata).takeUnretainedValue()
                io.host?.surfaceResized(
                    columns: Int(columns), rows: Int(rows), cellWidth: Int(cellWidth), cellHeight: Int(cellHeight))
            },
            focus: { userdata, focused in
                guard let userdata else { return }
                let io = Unmanaged<GhosttyExternalIO>.fromOpaque(userdata).takeUnretainedValue()
                io.host?.surfaceFocused(focused)
            })
        return withUnsafePointer(to: &callbacks) { body($0) }
    }
}
