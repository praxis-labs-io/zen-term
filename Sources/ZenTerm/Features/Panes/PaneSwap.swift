import AppKit
import PaneKit

struct PaneSwap {
    private let moving: PaneID
    private let starts: [PaneID: CGRect]

    init?(in canvas: NSView, hosts: [PaneID: PanelHostView], moving: PaneID) {
        guard hosts.count == 2, canvas.window != nil, !canvas.isHiddenOrHasHiddenAncestor,
            !Motion.isReduceMotionEnabled()
        else { return nil }
        self.moving = moving
        starts = hosts.compactMapValues { host in
            guard let slot = host.superview as? SplitContainerView, let parent = slot.superview else { return nil }
            let frame = slot.visiblePaneFrame
            return parent.convert(frame, to: canvas)
        }
    }

    func animate(in canvas: NSView, hosts: [PaneID: PanelHostView]) {
        for (id, host) in hosts {
            guard let start = starts[id], let slot = host.superview as? SplitContainerView,
                let parent = slot.superview
            else { continue }
            slot.slide(from: parent.convert(start, from: canvas), lifted: id == moving)
        }
    }
}
