import AppKit

// The frame the user last gave a window, for the next launch's window.
final class WindowFrameMemory {
    static let key = "LastWindowFrame"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var frame: NSRect? {
        guard let stored = defaults.string(forKey: Self.key) else { return nil }
        let frame = NSRectFromString(stored)
        return frame.width > 0 && frame.height > 0 ? frame : nil
    }

    // A full screen or minimized frame is not one the user placed, and a window not yet shown has not been placed.
    func remember(_ window: NSWindow, placedFrame: NSRect) {
        guard window.isVisible, !window.isMiniaturized, !window.styleMask.contains(.fullScreen) else { return }
        defaults.set(NSStringFromRect(placedFrame), forKey: Self.key)
    }
}
