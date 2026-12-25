import AppKit

// Observe the visit's input before a child consumes it. Geometry includes nested controls, WebKit and inert panes.
final class SampleInput {
    private let tour: SampleTour
    private let regions: [NSView]
    private var buttons: Set<Int> = []

    init(_ tour: SampleTour, in regions: [NSView], lifetime: ShowcaseLifetime) {
        self.tour = tour
        self.regions = regions
        lifetime.onInput = { [self] in receive($0) }
        tour.hold(.voiceOver, NSWorkspace.shared.isVoiceOverEnabled)
        let voiceOver = NSWorkspace.shared.observe(\.isVoiceOverEnabled) { [weak tour] _, _ in
            Task { @MainActor [weak tour] in
                tour?.hold(.voiceOver, NSWorkspace.shared.isVoiceOverEnabled)
            }
        }
        lifetime.onCancel { voiceOver.invalidate() }
    }

    private func contains(_ event: NSEvent) -> Bool {
        regions.contains { view in
            view.window === event.window && !view.isHiddenOrHasHiddenAncestor
                && view.visibleRect.contains(view.convert(event.locationInWindow, from: nil))
        }
    }

    private var hasFocus: Bool {
        guard let first = regions.first?.window?.firstResponder as? NSView else { return false }
        return regions.contains { first.isDescendant(of: $0) }
    }

    private func receive(_ event: NSEvent) -> (() -> Void)? {
        switch event.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            guard contains(event) else { return nil }
            let button = event.buttonNumber
            buttons.insert(button)
            tour.hold(.press, true)
            tour.inputMode(keyboard: false, focused: false)
            // AppKit's tracking loop can consume the release before mouseDown returns.
            return { [weak self] in
                if NSEvent.pressedMouseButtons & (1 << button) == 0 { self?.release(button) }
            }
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            release(event.buttonNumber)
        case .scrollWheel:
            if event.scrollingDeltaX != 0 || event.scrollingDeltaY != 0, contains(event) { tour.interact() }
        case .keyDown:
            let focused = hasFocus
            tour.inputMode(keyboard: true, focused: focused)
            if focused { tour.interact() }
            return { [weak self] in
                guard let self else { return }
                tour.focusChanged(hasFocus)
            }
        default: break
        }
        return nil
    }

    private func release(_ button: Int) {
        guard buttons.remove(button) != nil, buttons.isEmpty else { return }
        tour.interact()
        tour.hold(.press, false)
    }
}
