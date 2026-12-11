import AppKit

// Never sets `wantsLayer`: libghostty attaches its own Metal layer, making this view layer-hosting. Its host takes
// every event, so a pointer over the drawing still reaches the pane.
final class GhosttyCanvasView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
