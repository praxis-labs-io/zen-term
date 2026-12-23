import CoreGraphics

// Where libghostty draws inside a pane: the pane's own grid, or another viewer's that it pads or crops.
struct GridPlacement: Equatable {
    struct Size: Equatable {
        var columns: Int
        var rows: Int
    }

    struct SizePush: Equatable {
        var pixels: (width: Int, height: Int)
        var laysOutPane: Bool
        var fitted: Size?

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.pixels == rhs.pixels && lhs.laysOutPane == rhs.laysOutPane && lhs.fitted == rhs.fitted
        }
    }

    var bounds: CGSize
    var scale: CGFloat
    var cellWidthPixels: Int
    var cellHeightPixels: Int
    var inset: CGFloat
    // Nil draws the grid the pane holds.
    var drawn: Size?
    // From the drawing's top to the bottom of the cursor's row, in points, as `ghostty_surface_ime_point` gives it.
    var cursorBottom: CGFloat?

    // libghostty pads each side by the inset scaled to whole pixels.
    private var paddingPixels: Int { Int((inset * scale).rounded(.down)) }

    private var boundsPixels: (width: Int, height: Int) { (Int(bounds.width * scale), Int(bounds.height * scale)) }

    var fitted: Size {
        let pixels = boundsPixels
        return Size(
            columns: max(1, (pixels.width - 2 * paddingPixels) / max(cellWidthPixels, 1)),
            rows: max(1, (pixels.height - 2 * paddingPixels) / max(cellHeightPixels, 1)))
    }

    // What libghostty sizes its grid from.
    var pixelSize: (width: Int, height: Int) {
        guard let drawn else { return boundsPixels }
        return (drawn.columns * cellWidthPixels + 2 * paddingPixels, drawn.rows * cellHeightPixels + 2 * paddingPixels)
    }

    func sizePush(backing: CGSize?) -> SizePush? {
        let laidOut = backing.flatMap {
            $0.width >= 1 && $0.height >= 1 ? (width: Int($0.width), height: Int($0.height)) : nil
        }
        guard let pixels = drawn == nil ? laidOut : pixelSize, pixels.width >= 1, pixels.height >= 1 else {
            return nil
        }
        return SizePush(
            pixels: pixels, laysOutPane: laidOut != nil, fitted: drawn != nil && laidOut != nil ? fitted : nil)
    }

    // At least the pane, so libghostty fills the padding; top-anchored, shifted up to keep the cursor's row in view.
    var canvasFrame: CGRect {
        let pixels = pixelSize
        let width = max(bounds.width, CGFloat(pixels.width) / scale)
        let height = max(bounds.height, CGFloat(pixels.height) / scale)
        return CGRect(x: 0, y: bounds.height - height + hiddenTop(height: height), width: width, height: height)
    }

    var hiddenTop: CGFloat { hiddenTop(height: canvasFrame.height) }

    private func hiddenTop(height: CGFloat) -> CGFloat {
        guard let cursorBottom, height > bounds.height else { return 0 }
        let below = cursorBottom + CGFloat(paddingPixels) / scale - bounds.height
        return min(max(below, 0), height - bounds.height)
    }
}
