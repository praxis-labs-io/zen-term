import Foundation
internal import GhosttyKit

/// Feeds program output into a surface started on the external backend, from any thread.
public final class GhosttyExternalIO: @unchecked Sendable {
    private let lock = NSLock()
    // Held across the ghostty call to keep feeds in order; `lock` never is, as that call can park on the app mailbox.
    private let feeding = NSLock()
    private var surfacePtr: ghostty_surface_t?
    private var isFeeding = false
    private var freeAfterFeed: (() -> Void)?
    private weak var host: ExternalTerminalIO?
    private var isEnded = false
    private var wrote = false

    var hasWritten: Bool { lock.withLock { wrote } }

    init(host: ExternalTerminalIO) {
        self.host = host
    }

    public func feed(_ bytes: Data) {
        feeding.lock()
        defer { feeding.unlock() }
        let target: ghostty_surface_t? = lock.withLock {
            isFeeding = surfacePtr != nil
            return surfacePtr
        }
        guard let target else { return }
        bytes.withUnsafeBytes { buf in
            guard let base = buf.baseAddress, !buf.isEmpty else { return }
            ghostty_surface_external_output(target, base.assumingMemoryBound(to: UInt8.self), buf.count)
        }
        let freesAfter: Bool = lock.withLock {
            isFeeding = false
            return freeAfterFeed != nil
        }
        if freesAfter { DispatchQueue.main.async { self.runFreeAfterFeed() } }
    }

    // Main takes the free from here, so the last release of what it keeps alive lands on main.
    private func runFreeAfterFeed() {
        let free: (() -> Void)? = lock.withLock {
            defer { freeAfterFeed = nil }
            return freeAfterFeed
        }
        free?()
    }

    var hasFreeAfterFeed: Bool { lock.withLock { freeAfterFeed != nil } }

    func attach(_ surface: ghostty_surface_t) {
        lock.withLock { surfacePtr = surface }
    }

    // Never waits on the feed in flight, which can be parked on the app mailbox that only main drains.
    func detach(then free: @escaping () -> Void) {
        let freesNow: Bool = lock.withLock {
            surfacePtr = nil
            if isFeeding { freeAfterFeed = free }
            return !isFeeding
        }
        if freesNow { free() }
    }

    func end(by closer: TerminalCloser) {
        let ending: ExternalTerminalIO? = lock.withLock {
            surfacePtr = nil
            defer { isEnded = true }
            return isEnded ? nil : host
        }
        guard let ending else { return }
        if Thread.isMainThread { return ending.surfaceTerminated(by: closer) }
        DispatchQueue.main.async { ending.surfaceTerminated(by: closer) }
    }

    private var liveHost: ExternalTerminalIO? { lock.withLock { isEnded ? nil : host } }

    func shown(_ shown: Bool) {
        liveHost?.surfaceShown(shown)
    }

    func interrupt(_ done: @escaping (Bool) -> Void) {
        guard let host = liveHost else { return done(false) }
        host.surfaceInterrupted(done)
    }

    func themed(_ theme: TerminalTheme) {
        liveHost?.surfaceThemed(theme)
    }

    func fits(columns: Int, rows: Int) {
        liveHost?.surfaceFits(columns: columns, rows: rows)
    }

    func withCallbacks<T>(_ body: (UnsafePointer<ghostty_external_io_s>) -> T) -> T {
        var callbacks = ghostty_external_io_s(
            userdata: Unmanaged.passUnretained(self).toOpaque(),
            write: { userdata, bytes, count in
                guard let userdata, let bytes else { return }
                let io = Unmanaged<GhosttyExternalIO>.fromOpaque(userdata).takeUnretainedValue()
                io.lock.withLock { io.wrote = true }
                io.liveHost?.surfaceWrote(Data(bytes: bytes, count: count))
            },
            automatic: { userdata, bytes, count in
                guard let userdata, let bytes else { return }
                let io = Unmanaged<GhosttyExternalIO>.fromOpaque(userdata).takeUnretainedValue()
                io.liveHost?.surfaceAnswered(Data(bytes: bytes, count: count))
            },
            resize: { userdata, columns, rows, cellWidth, cellHeight in
                guard let userdata else { return }
                let io = Unmanaged<GhosttyExternalIO>.fromOpaque(userdata).takeUnretainedValue()
                io.liveHost?.surfaceResized(
                    columns: Int(columns), rows: Int(rows), cellWidth: Int(cellWidth), cellHeight: Int(cellHeight))
            },
            focus: { userdata, focused in
                guard let userdata else { return }
                let io = Unmanaged<GhosttyExternalIO>.fromOpaque(userdata).takeUnretainedValue()
                io.liveHost?.surfaceFocused(focused)
            })
        return withUnsafePointer(to: &callbacks) { body($0) }
    }
}
