import Foundation

// A late restore may replace the temporary terminal after the tour has placed it, but not after the user moved it.
struct LaunchWindowFrame {
    private(set) var untouchedFrame: NSRect
    private(set) var replacementFrame: NSRect?

    init(_ frame: NSRect) {
        untouchedFrame = frame
    }

    mutating func inherit(_ frame: NSRect, from previous: NSRect, applied: NSRect) {
        guard previous == untouchedFrame else { return }
        untouchedFrame = applied
        replacementFrame = frame
    }
}
