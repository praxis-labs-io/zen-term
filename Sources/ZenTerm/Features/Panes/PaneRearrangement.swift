import CoreGraphics
import PaneKit

import enum ZenTermCore.CommandId

// A change to the layout of the panes already in a tab. Flip Vertical mirrors a column, Flip Horizontal a row.
nonisolated enum PaneRearrangement: CaseIterable, Hashable, Sendable {
    case moveLeft, moveRight, moveUp, moveDown
    case flipVertical, flipHorizontal
    case equalize, equalizeAll

    var command: CommandId {
        switch self {
        case .moveLeft: return .movePaneLeft
        case .moveRight: return .movePaneRight
        case .moveUp: return .movePaneUp
        case .moveDown: return .movePaneDown
        case .flipVertical: return .flipVertical
        case .flipHorizontal: return .flipHorizontal
        case .equalize: return .equalizePanes
        case .equalizeAll: return .equalizeAllPanes
        }
    }

    // What Focus Mode has to end for, as its toast says it.
    var verb: String {
        switch self {
        case .moveLeft, .moveRight, .moveUp, .moveDown: return "move a pane"
        case .flipVertical, .flipHorizontal: return "flip panes"
        case .equalize, .equalizeAll: return "equalize panes"
        }
    }

    // Nil when the layout has nothing for this to change.
    func applied(
        to tree: PaneTree, around leaf: PaneID, frames: [PaneID: CGRect], newSplit: () -> SplitID
    ) -> PaneTree? {
        switch self {
        case .moveLeft: return tree.moving(leaf, .left, frames: frames, newSplit: newSplit)
        case .moveRight: return tree.moving(leaf, .right, frames: frames, newSplit: newSplit)
        case .moveUp: return tree.moving(leaf, .up, frames: frames, newSplit: newSplit)
        case .moveDown: return tree.moving(leaf, .down, frames: frames, newSplit: newSplit)
        case .flipVertical: return tree.flippingRun(on: .horizontal, around: leaf, newSplit: newSplit)
        case .flipHorizontal: return tree.flippingRun(on: .vertical, around: leaf, newSplit: newSplit)
        case .equalize: return tree.equalizingRun(of: leaf, newSplit: newSplit)
        case .equalizeAll: return tree.equalizingAllRuns(newSplit: newSplit)
        }
    }
}
