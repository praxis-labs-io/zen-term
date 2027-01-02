internal import GhosttyKit
import ZenTermCore

// What a color change from the program in a terminal does to its surface. A reset is carried as a color:
// libghostty's `DynamicRGB.reset` pins `override = default`, never null.
enum ColorChangeEffect: Equatable {
    case background(Rgb)
    case ignored

    init(_ change: ghostty_action_color_change_s) {
        guard change.kind == GHOSTTY_ACTION_COLOR_KIND_BACKGROUND else {
            self = .ignored
            return
        }
        self = .background(Rgb(r: change.r, g: change.g, b: change.b))
    }
}
