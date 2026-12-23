import CoreGraphics

// What a drag shows over a drawer that will take the pane: a labeled bar along its edge of the tab, whether the drawer
// is open, hidden or empty.
struct DrawerDrop {
    let edge: DrawerEdge
    // Names the pane the drop swaps out, held in a hidden drawer too.
    let swap: String?

    static func name(of edge: DrawerEdge) -> String { edge == .bottom ? "Bottom Drawer" : "Right Drawer" }

    static let barThickness = ChromeMetrics.Spacing.s20

    func mark(in bounds: CGRect) -> PaneDropMark {
        let thickness = Self.barThickness
        let bar =
            switch edge {
            case .bottom: CGRect(x: bounds.minX, y: bounds.maxY - thickness, width: bounds.width, height: thickness)
            case .right: CGRect(x: bounds.maxX - thickness, y: bounds.minY, width: thickness, height: bounds.height)
            }
        return PaneDropMark(shape: .bar(bar, edge), label: swap ?? Self.name(of: edge))
    }
}
