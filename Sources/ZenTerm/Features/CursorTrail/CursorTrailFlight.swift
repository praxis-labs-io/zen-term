import Foundation

// One trip of the cursor: the corners facing the way it moves are there at once, and the ones behind catch up.
nonisolated struct CursorTrailFlight {
    // Named with y up, as the window's coordinates run.
    struct Quad: Equatable {
        var topLeft: CGPoint
        var topRight: CGPoint
        var bottomRight: CGPoint
        var bottomLeft: CGPoint

        init(topLeft: CGPoint, topRight: CGPoint, bottomRight: CGPoint, bottomLeft: CGPoint) {
            self.topLeft = topLeft
            self.topRight = topRight
            self.bottomRight = bottomRight
            self.bottomLeft = bottomLeft
        }

        init(_ rect: CGRect) {
            self.init(
                topLeft: CGPoint(x: rect.minX, y: rect.maxY), topRight: CGPoint(x: rect.maxX, y: rect.maxY),
                bottomRight: CGPoint(x: rect.maxX, y: rect.minY), bottomLeft: CGPoint(x: rect.minX, y: rect.minY))
        }

        var corners: [CGPoint] { [topLeft, topRight, bottomRight, bottomLeft] }

        var center: CGPoint {
            CGPoint(
                x: corners.map(\.x).reduce(0, +) / CGFloat(corners.count),
                y: corners.map(\.y).reduce(0, +) / CGFloat(corners.count))
        }
    }

    // In cursor heights. A trail for each typed character flashes, and keeps the window server drawing between keys.
    private static let shortestMove: CGFloat = 1.5

    let start: Quad
    let target: CGRect
    let began: TimeInterval
    let duration: TimeInterval
    private let dx: CGFloat
    private let dy: CGFloat

    // `keepsWidth` treats a diagonal move as straight along its longer axis, so its tail never narrows to a point.
    init?(
        from start: Quad, to target: CGRect, at began: TimeInterval, duration: TimeInterval, keepsWidth: Bool = false
    ) {
        let end = Quad(target).center
        let moved = hypot(end.x - start.center.x, end.y - start.center.y)
        guard moved > target.height * Self.shortestMove else { return nil }
        self.start = start
        self.target = target
        self.began = began
        self.duration = duration
        let across = end.x - start.center.x
        let along = end.y - start.center.y
        dx = keepsWidth && abs(across) < abs(along) ? 0 : Self.sign(across)
        dy = keepsWidth && abs(across) >= abs(along) ? 0 : Self.sign(along)
    }

    func quad(at time: TimeInterval) -> Quad {
        let end = Quad(target)
        let age = time - began
        func corner(_ from: CGPoint, _ to: CGPoint, facing x: CGFloat, _ y: CGFloat) -> CGPoint {
            let progress = Self.progress(age: age, duration: duration * Self.lag(x * dx + y * dy))
            return CGPoint(x: from.x + (to.x - from.x) * progress, y: from.y + (to.y - from.y) * progress)
        }
        return Quad(
            topLeft: corner(start.topLeft, end.topLeft, facing: -1, 1),
            topRight: corner(start.topRight, end.topRight, facing: 1, 1),
            bottomRight: corner(start.bottomRight, end.bottomRight, facing: 1, -1),
            bottomLeft: corner(start.bottomLeft, end.bottomLeft, facing: -1, -1))
    }

    // The middle of the blunt edge behind a straight move, or nil for a diagonal one, whose tail is a point.
    func bluntTail(at time: TimeInterval) -> CGPoint? {
        let quad = quad(at: time)
        func middle(_ one: CGPoint, _ other: CGPoint) -> CGPoint {
            CGPoint(x: (one.x + other.x) / 2, y: (one.y + other.y) / 2)
        }
        switch (dx, dy) {
        case (1, 0): return middle(quad.topLeft, quad.bottomLeft)
        case (-1, 0): return middle(quad.topRight, quad.bottomRight)
        case (0, 1): return middle(quad.bottomLeft, quad.bottomRight)
        case (0, -1): return middle(quad.topLeft, quad.topRight)
        default: return nil
        }
    }

    // The share of the duration a corner takes, from how far it faces along the move.
    private static func lag(_ facing: CGFloat) -> Double {
        if facing > 0 { return 0 }
        return facing < 0 ? 1 : 0.5
    }

    // Circular ease out, the curve the bundled `cursor_warp` shader uses.
    private static func progress(age: TimeInterval, duration: TimeInterval) -> CGFloat {
        guard duration > 0 else { return 1 }
        let share = min(max(age / duration, 0), 1)
        return CGFloat((1 - (share - 1) * (share - 1)).squareRoot())
    }

    private static func sign(_ value: CGFloat) -> CGFloat {
        if value == 0 { return 0 }
        return value > 0 ? 1 : -1
    }
}
