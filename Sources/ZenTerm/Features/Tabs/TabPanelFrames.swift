import CoreGraphics

// Where a tab's canvas and its open drawers sit in the tab, from its top left, for a given set of open drawers.
struct TabPanelFrames: Equatable {
    let canvas: CGRect
    private(set) var drawers: [DrawerEdge: CGRect] = [:]

    init(in size: CGSize, open: Set<DrawerEdge>, bottomRatio: CGFloat, rightRatio: CGFloat, gap: CGFloat) {
        var canvas = CGRect(origin: .zero, size: size)
        if open.contains(.right) {
            let width = size.width * rightRatio
            drawers[.right] = CGRect(x: size.width - width, y: 0, width: width, height: size.height)
            canvas.size.width = size.width - width - gap
        }
        if open.contains(.bottom) {
            let height = size.height * bottomRatio
            drawers[.bottom] = CGRect(x: 0, y: size.height - height, width: canvas.width, height: height)
            canvas.size.height = size.height - height - gap
        }
        self.canvas = canvas
    }
}
