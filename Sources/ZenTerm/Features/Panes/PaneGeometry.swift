import AppKit
import ControlProtocol

// What a tab draws where: its canvas size, and each drawn pane's frame by token, origin top left.
struct PaneGeometry {
    struct Placed: Equatable {
        let frame: CGRect
        let inWindow: Bool
    }

    let canvas: CGSize?
    let byToken: [Int: Placed]

    var size: ListResult.Size? {
        canvas.map { ListResult.Size(width: Double($0.width), height: Double($0.height)) }
    }

    func placing(_ pane: ListResult.Pane) -> ListResult.Pane {
        guard let token = pane.token, let placed = byToken[token] else { return pane }
        return pane.placing(bounds: Self.bounds(of: placed.frame), boundsIn: placed.inWindow ? .window : nil)
    }

    static func bounds(of f: CGRect) -> ListResult.Bounds {
        ListResult.Bounds(x: Double(f.minX), y: Double(f.minY), width: Double(f.width), height: Double(f.height))
    }

    // The pane's chrome around its content: a drawer's or canvas pane's host, or a float's card.
    static func chrome(of content: NSView) -> NSView? {
        sequence(first: content, next: \.superview).first { $0 is PanelHostView || $0.superview is SurfaceFloatOverlay }
    }

    static func flipped(_ view: NSView, in target: NSView) -> CGRect {
        let f = view.convert(view.bounds, to: target)
        guard !target.isFlipped else { return f }
        return CGRect(x: f.minX, y: target.bounds.height - f.maxY, width: f.width, height: f.height)
    }
}
