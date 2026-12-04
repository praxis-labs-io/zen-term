import Foundation
import GhosttyKit

/// Feeds program output into a surface started on the external backend, from any thread.
public final class GhosttyExternalIO: @unchecked Sendable {
    private let lock = NSLock()
    private var surfacePtr: ghostty_surface_t?
    private weak var host: ExternalTerminalIO?
    private var isEnded = false

    init(host: ExternalTerminalIO) {
        self.host = host
    }

    public func feed(_ bytes: Data) {
        lock.lock()
        defer { lock.unlock() }
        guard let surfacePtr else { return }
        bytes.withUnsafeBytes { buf in
            guard let base = buf.baseAddress, buf.count > 0 else { return }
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

    func withCallbacks<T>(_ body: (UnsafePointer<ghostty_external_io_s>) -> T) -> T {
        var callbacks = ghostty_external_io_s(
            userdata: Unmanaged.passUnretained(self).toOpaque(),
            write: { userdata, bytes, count in
                guard let userdata, let bytes else { return }
                let io = Unmanaged<GhosttyExternalIO>.fromOpaque(userdata).takeUnretainedValue()
                io.host?.surfaceWrote(Data(bytes: bytes, count: count))
            },
            resize: { userdata, columns, rows, _, _ in
                guard let userdata else { return }
                let io = Unmanaged<GhosttyExternalIO>.fromOpaque(userdata).takeUnretainedValue()
                io.host?.surfaceResized(columns: Int(columns), rows: Int(rows))
            })
        return withUnsafePointer(to: &callbacks) { body($0) }
    }
}
