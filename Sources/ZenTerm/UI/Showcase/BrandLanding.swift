import AppKit

// The panels the welcome screen's two cards land on, left then right, and when each view of that screen fades in.
struct BrandLanding {
    struct Part {
        let view: NSView
        let beat: TimeInterval
        let span: TimeInterval
    }

    var panels: [NSView] = []
    var parts: [Part] = []

    func draw(_ leave: Motion.Brand) {
        for part in parts { part.view.alphaValue = leave.progress(part.beat, part.span) }
    }

    func settle() {
        for part in parts { part.view.alphaValue = 1 }
    }
}
