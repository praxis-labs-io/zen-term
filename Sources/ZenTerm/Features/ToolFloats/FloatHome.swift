import AppKit

struct FloatHome {
    enum Edge { case above, below, trailing }

    let view: NSView
    let edge: Edge

    func rect(in window: NSWindow?) -> CGRect? {
        guard let window, view.window === window, !view.isHiddenOrHasHiddenAncestor,
            !view.bounds.isEmpty, view.visibleRect.contains(view.bounds), let root = window.contentView
        else { return nil }
        let bounds = view.convert(view.bounds, to: nil)
        let target = Self.target(beside: bounds, edge: edge)
        return root.convert(root.bounds, to: nil).contains(target) ? target : nil
    }

    static func target(beside bounds: CGRect, edge: Edge) -> CGRect {
        let side = ChromeMetrics.Height.xs
        let gap = ChromeMetrics.Spacing.s4
        switch edge {
        case .above:
            return CGRect(x: bounds.midX - side / 2, y: bounds.maxY + gap, width: side, height: side)
        case .below:
            return CGRect(x: bounds.midX - side / 2, y: bounds.minY - gap - side, width: side, height: side)
        case .trailing:
            return CGRect(x: bounds.maxX + gap, y: bounds.midY - side / 2, width: side, height: side)
        }
    }
}
