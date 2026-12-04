import Foundation
import ServerKit

// Joins an external-backend surface to its server terminal: input, size, focus and display out, output in.
final class ServerTerminalLink: ExternalTerminalIO, @unchecked Sendable {
    let key: ObjectIdentifier
    weak var surface: GhosttySurface?
    private weak var server: TerminalServer?
    private let lock = NSLock()
    private var attachment: ServerAttachment?
    private var unsent = Data()
    private var lastSize: (columns: Int, rows: Int)?
    private var lastFocus: Bool?
    private var lastDisplay = ViewerDisplay()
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

    var display: ViewerDisplay? { lock.withLock { lastDisplay == ViewerDisplay() ? nil : lastDisplay } }

    func bind(_ attachment: ServerAttachment) -> Bool {
        lock.withLock {
            guard !isEnded else { return false }
            self.attachment = attachment
            if let lastSize { attachment.resize(columns: lastSize.columns, rows: lastSize.rows) }
            if lastDisplay != ViewerDisplay() { attachment.report(lastDisplay) }
            if let lastFocus { attachment.focus(lastFocus) }
            if !unsent.isEmpty { attachment.write(unsent) }
            unsent = Data()
            lastFocus = nil
            return true
        }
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

    func surfaceAnswered(_ bytes: Data) {
        let target: ServerAttachment? = lock.withLock { isEnded ? nil : attachment }
        target?.answer(bytes)
    }

    func surfaceResized(columns: Int, rows: Int, cellWidth: Int, cellHeight: Int) {
        let target: ServerAttachment? = lock.withLock {
            guard !isEnded else { return nil }
            lastSize = (columns, rows)
            return attachment
        }
        target?.resize(columns: columns, rows: rows)
        updateDisplay {
            $0.cellWidth = cellWidth
            $0.cellHeight = cellHeight
        }
    }

    func surfaceFocused(_ focused: Bool) {
        let target: ServerAttachment? = lock.withLock {
            guard !isEnded else { return nil }
            if attachment == nil { lastFocus = focused }
            return attachment
        }
        target?.focus(focused)
    }

    func surfaceThemed(_ theme: TerminalTheme) {
        updateDisplay {
            $0.background = theme.background.hex
            $0.foreground = theme.foreground.hex
            $0.cursor = theme.cursor.hex
        }
    }

    // Reports under the lock, so a theme on the main thread and a cell size on the IO thread reach the server in order.
    private func updateDisplay(_ change: (inout ViewerDisplay) -> Void) {
        lock.withLock {
            guard !isEnded else { return }
            var display = lastDisplay
            change(&display)
            guard display != lastDisplay else { return }
            lastDisplay = display
            attachment?.report(display)
        }
    }

    func surfaceTerminated() {
        MainActor.assumeIsolated { server?.terminated(self) }
    }
}
