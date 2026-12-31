import AppKit

// The panels the welcome screen's two cards land on, left then right, and when each view of that screen fades in.
struct BrandLanding {
    var panels: [NSView] = []
    var parts: [(view: NSView, beat: TimeInterval)] = []

    func draw(_ leave: Motion.Brand) {
        for (view, beat) in parts { view.alphaValue = leave.progress(beat, Motion.Brand.Leave.fade) }
    }

    func settle() {
        for (view, _) in parts { view.alphaValue = 1 }
    }
}
