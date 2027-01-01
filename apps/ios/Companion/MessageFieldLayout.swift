import SwiftUI

/// Places the button before a message, its text and the button after it. They share a row until the field `isOpen`, and
/// then the text has a row of its own above them.
struct MessageFieldLayout: Layout {
    let isOpen: Bool

    private static let inset: CGFloat = 20

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions().width
        let parts = Parts(subviews)
        let text = parts.text.sizeThatFits(.init(width: textFrame(parts, in: width).width, height: nil)).height
        let buttons = max(parts.before.height, parts.after.height)
        return CGSize(width: width, height: isOpen ? text + buttons : max(text, buttons))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        let parts = Parts(subviews)
        let text = textFrame(parts, in: bounds.width)
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.maxY), anchor: .bottomLeading, proposal: .unspecified)
        parts.text.place(
            at: CGPoint(x: bounds.minX + text.start, y: bounds.minY), proposal: .init(width: text.width, height: nil))
        subviews[2].place(at: CGPoint(x: bounds.maxX, y: bounds.maxY), anchor: .bottomTrailing, proposal: .unspecified)
    }

    private func textFrame(_ parts: Parts, in width: CGFloat) -> (start: CGFloat, width: CGFloat) {
        if isOpen { return (Self.inset, width - 2 * Self.inset) }
        let start = max(parts.before.width, Self.inset)
        return (start, width - start - parts.after.width)
    }

    private struct Parts {
        let before: CGSize
        let text: LayoutSubview
        let after: CGSize

        init(_ subviews: Subviews) {
            before = subviews[0].sizeThatFits(.unspecified)
            text = subviews[1]
            after = subviews[2].sizeThatFits(.unspecified)
        }
    }
}
