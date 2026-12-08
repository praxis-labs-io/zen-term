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
        let free: (() -> Void)? = lock.withLock {
            isFeeding = false
            defer { freeAfterFeed = nil }
            return freeAfterFeed
        }
        if let free { DispatchQueue.main.async(execute: free) }
    }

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

    // For deinit, which can't outlive the feed in flight, so main ticks the app to drain the mailbox it may park on.
    func detachWaitingOutFeed() {
        lock.withLock { surfacePtr = nil }
        guard Thread.isMainThread else { return feeding.withLock {} }
        while !feeding.lock(before: Date(timeIntervalSinceNow: Self.tickInterval)) { GhosttyApp.shared.tick() }
        feeding.unlock()
    }

    private static let tickInterval: TimeInterval = 0.002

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
                io.lock.withLock { io.wrote = true }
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
