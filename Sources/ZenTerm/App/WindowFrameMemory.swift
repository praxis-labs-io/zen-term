import AppKit

// The frame of the window last moved, resized or brought to the front, for the next launch's window. Main-thread only.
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
    func remember(_ window: NSWindow) {
        guard window.isVisible, !window.isMiniaturized, !window.styleMask.contains(.fullScreen) else { return }
        defaults.set(NSStringFromRect(window.frame), forKey: Self.key)
    }
}
