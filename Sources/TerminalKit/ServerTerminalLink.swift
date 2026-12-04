import Foundation
import ServerKit

// Joins one external-backend surface to its server terminal: keystrokes and size out, output in.
final class ServerTerminalLink: ExternalTerminalIO, @unchecked Sendable {
    let key: ObjectIdentifier
    weak var surface: GhosttySurface?
    private weak var server: TerminalServer?
    private let lock = NSLock()
    private var attachment: ServerAttachment?
    private var unsent = Data()
    private var lastSize: (columns: Int, rows: Int)?
    private var output: GhosttyExternalIO?
    private var isEnded = false

    @MainActor var address: String?

    init(surface: GhosttySurface, server: TerminalServer) {
        key = ObjectIdentifier(surface)
        self.surface = surface
        self.server = server
    }

    var feed: GhosttyExternalIO? {
        get { lock.withLock { output } }
        set { lock.withLock { output = newValue } }
    }

    var size: (columns: Int, rows: Int)? { lock.withLock { lastSize } }

    func bind(_ attachment: ServerAttachment) -> Bool {
        let held: (Data, (columns: Int, rows: Int)?)? = lock.withLock {
            guard !isEnded else { return nil }
            self.attachment = attachment
            defer { unsent = Data() }
            return (unsent, lastSize)
        }
        guard let (pending, size) = held else { return false }
        if let size { attachment.resize(columns: size.columns, rows: size.rows) }
        if !pending.isEmpty { attachment.write(pending) }
        return true
    }

    @discardableResult
    func end() -> ServerAttachment? {
        lock.withLock {
            isEnded = true
            output = nil
            defer { attachment = nil }
            return attachment
        }
    }

    func receive(_ event: ServerAttachment.Event) {
        switch event {
        case .output(let bytes):
            feed?.feed(bytes)
        case .reattached:
            break
        case .ended(let ending):
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                MainActor.assumeIsolated { self.server?.ended(self, ending) }
            }
        }
    }

    func surfaceWrote(_ bytes: Data) {
        let target: ServerAttachment? = lock.withLock {
            guard !isEnded else { return nil }
            if attachment == nil { unsent.append(bytes) }
            return attachment
        }
        target?.write(bytes)
    }

    func surfaceResized(columns: Int, rows: Int) {
        let target: ServerAttachment? = lock.withLock {
            guard !isEnded else { return nil }
            lastSize = (columns, rows)
            return attachment
        }
        target?.resize(columns: columns, rows: rows)
    }

    func surfaceTerminated() {
        MainActor.assumeIsolated { server?.terminated(self) }
    }
}
