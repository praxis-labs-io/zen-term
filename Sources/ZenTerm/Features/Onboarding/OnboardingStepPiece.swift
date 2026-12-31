import AppKit

// The right card's part of a step.
struct OnboardingStepPiece {
    let view: NSView
    var focusStops: () -> [NSView] = { [] }
    // Nil leaves the keyboard on the footer.
    var initialFocus: NSView?
}
