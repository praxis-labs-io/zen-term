import AppKit

// Typing hides the pointer, and rows scrolling or re-laying out under it still get hover: neither is the person pointing.
enum PointerRest {
    static var pointerLocation: () -> NSPoint = { NSEvent.mouseLocation }
    private static var restingAt: NSPoint?
    // As far as a press travels before it is a drag: above a mouse's drift, below a move the eye would miss.
    private static let driftDistance = ChromeMetrics.Spacing.s4

    static var isResting: Bool {
        guard let restingAt else { return false }
        let pointer = pointerLocation()
        return hypot(pointer.x - restingAt.x, pointer.y - restingAt.y) <= driftDistance
    }

    // Keeps the first resting point, or a held arrow would restart the distance and a slow move would never add up.
    static func restUntilPointerMoves() {
        guard !isResting else { return }
        let began = restingAt == nil
        restingAt = pointerLocation()
        if began { restDidChange() }
    }

    static func claimPointerMove() -> Bool {
        guard restingAt != nil else { return true }
        guard !isResting else { return false }
        restingAt = nil
        restDidChange()
        return true
    }

    private static func restDidChange() {
        MainActor.assumeIsolated {
            let hosts = NSApp?.windows.compactMap(\.contentView)
                .flatMap { $0.descendants(ofType: (any HoverSuppressing).self) }
            for host in hosts ?? [] { host.pointerRestDidChange() }
        }
    }

    static func resetForTesting() {
        restingAt = nil
        pointerLocation = { NSEvent.mouseLocation }
    }
}
