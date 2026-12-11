import CoreGraphics

// Where libghostty draws inside a pane: the pane's own grid, or another viewer's that it pads or crops.
struct GridPlacement: Equatable {
    struct Size: Equatable {
        var columns: Int
        var rows: Int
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
