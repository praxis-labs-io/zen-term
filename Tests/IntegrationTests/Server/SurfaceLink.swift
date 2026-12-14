import Foundation
import ServerKit
import TerminalKit

// The surface's keystrokes, replies, size and focus go to its attachment once there is one.
final class SurfaceLink: ExternalTerminalIO, @unchecked Sendable {
    private let lock = NSLock()
    private var target: ServerAttachment?

    var attachment: ServerAttachment? {
        get { lock.withLock { target } }
        set { lock.withLock { target = newValue } }
    }

    func surfaceWrote(_ bytes: Data) { attachment?.write(bytes) }
    func surfaceAnswered(_ bytes: Data) { attachment?.answer(bytes) }
    func surfaceResized(columns: Int, rows: Int, cellWidth: Int, cellHeight: Int) {
        attachment?.resize(columns: columns, rows: rows)
    }
    func surfaceFocused(_ focused: Bool) { attachment?.focus(focused) }
    func surfaceThemed(_ theme: TerminalTheme) {}
    func surfaceTerminated(by closer: TerminalCloser) {}
}
