import CoreGraphics

// What a drag shows over a drawer that will take the pane: an open one's frame, or a bar along a closed one's edge.
struct DrawerDrop {
    let edge: DrawerEdge
    // Names the pane the drop swaps out, held in a closed drawer too.
    let swap: String?
    let openFrame: CGRect?

    static func name(of edge: DrawerEdge) -> String { edge == .bottom ? "Bottom Drawer" : "Right Drawer" }

    func shown(in bounds: CGRect) -> PaneDropOverlay.Shown {
        let label = swap ?? Self.name(of: edge)
        if let openFrame { return .preview(openFrame, label: label) }
        let reach = PaneCanvasController.dropReach
        switch edge {
        case .bottom:
            let bar = CGRect(x: bounds.minX, y: bounds.maxY - reach, width: bounds.width, height: reach)
            return .preview(bar, label: label)
        case .right:
            let bar = CGRect(x: bounds.maxX - reach, y: bounds.minY, width: reach, height: bounds.height)
            return .preview(bar, label: nil)
        }
    }
}
