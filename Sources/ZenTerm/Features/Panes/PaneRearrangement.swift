import CoreGraphics
import PaneKit

// A change to the layout of the panes already in a tab. Flip Vertical mirrors a column, Flip Horizontal a row.
nonisolated enum PaneRearrangement: CaseIterable, Hashable, Sendable {
    case moveLeft, moveRight, moveUp, moveDown
    case flipVertical, flipHorizontal
    case rotate, equalize, equalizeAll

    var actionToken: String {
        switch self {
        case .moveLeft: return "move_pane_left"
        case .moveRight: return "move_pane_right"
        case .moveUp: return "move_pane_up"
        case .moveDown: return "move_pane_down"
        case .flipVertical: return "flip_vertical"
        case .flipHorizontal: return "flip_horizontal"
        case .rotate: return "rotate_panes"
        case .equalize: return "equalize_panes"
        case .equalizeAll: return "equalize_all_panes"
        }
    }

    var commandTitle: String {
        switch self {
        case .moveLeft: return "Move Pane Left"
        case .moveRight: return "Move Pane Right"
        case .moveUp: return "Move Pane Up"
        case .moveDown: return "Move Pane Down"
        case .flipVertical: return "Flip Vertical"
        case .flipHorizontal: return "Flip Horizontal"
        case .rotate: return "Rotate Panes"
        case .equalize: return "Equalize Panes"
        case .equalizeAll: return "Equalize All Panes"
        }
    }

    // What Focus Mode has to end for, as its toast says it.
    var verb: String {
        switch self {
        case .moveLeft, .moveRight, .moveUp, .moveDown: return "move a pane"
        case .flipVertical, .flipHorizontal: return "flip panes"
        case .rotate: return "rotate panes"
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
        case .rotate: return tree.rotatingRun(of: leaf, newSplit: newSplit)
        case .equalize: return tree.equalizingRun(of: leaf, newSplit: newSplit)
        case .equalizeAll: return tree.equalizingAllRuns(newSplit: newSplit)
        }
    }
}

enum PaneRearrangeRefusal: Equatable {
    case focusMode, nothingToChange, tooSmall, drawer, float
}
