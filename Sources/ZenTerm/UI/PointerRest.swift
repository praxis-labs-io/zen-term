import AppKit

// Typing hides the pointer, and rows scrolling or re-laying out under it still get hover: neither is the person pointing.
enum PointerRest {
    static var pointerLocation: () -> NSPoint = { NSEvent.mouseLocation }
    private static var restingAt: NSPoint?

    static var isResting: Bool { restingAt.map { $0 == pointerLocation() } ?? false }

    static func restUntilPointerMoves() {
        let began = restingAt == nil
        restingAt = pointerLocation()
        if began { restDidChange() }
    }

    static func claimPointerMove() -> Bool {
        guard let restingAt else { return true }
        guard pointerLocation() != restingAt else { return false }
        Self.restingAt = nil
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
