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

        // A straight move has two corners behind it, so without this its tail is blunt where a diagonal one is a point.
        func pinchedBehind(dx: CGFloat, dy: CGFloat, by share: CGFloat) -> Quad {
            func pinch(_ one: inout CGPoint, _ other: inout CGPoint) {
                let middle = CGPoint(x: (one.x + other.x) / 2, y: (one.y + other.y) / 2)
                one = CGPoint(x: one.x + (middle.x - one.x) * share, y: one.y + (middle.y - one.y) * share)
                other = CGPoint(x: other.x + (middle.x - other.x) * share, y: other.y + (middle.y - other.y) * share)
            }
            var quad = self
            switch (dx, dy) {
            case (1, 0): pinch(&quad.topLeft, &quad.bottomLeft)
            case (-1, 0): pinch(&quad.topRight, &quad.bottomRight)
            case (0, 1): pinch(&quad.bottomLeft, &quad.bottomRight)
            case (0, -1): pinch(&quad.topLeft, &quad.topRight)
            default: break
            }
            return quad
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

    init?(from start: Quad, to target: CGRect, at began: TimeInterval, duration: TimeInterval) {
        let end = Quad(target).center
        let moved = hypot(end.x - start.center.x, end.y - start.center.y)
        guard moved > target.height * Self.shortestMove else { return nil }
        self.start = start
        self.target = target
        self.began = began
        self.duration = duration
    }

    func quad(at time: TimeInterval) -> Quad {
        let end = Quad(target)
        let dx = Self.sign(end.center.x - start.center.x)
        let dy = Self.sign(end.center.y - start.center.y)
        let age = time - began
        func corner(_ from: CGPoint, _ to: CGPoint, facing x: CGFloat, _ y: CGFloat) -> CGPoint {
            let progress = Self.progress(age: age, duration: duration * Self.lag(x * dx + y * dy))
            return CGPoint(x: from.x + (to.x - from.x) * progress, y: from.y + (to.y - from.y) * progress)
        }
        let quad = Quad(
            topLeft: corner(start.topLeft, end.topLeft, facing: -1, 1),
            topRight: corner(start.topRight, end.topRight, facing: 1, 1),
            bottomRight: corner(start.bottomRight, end.bottomRight, facing: 1, -1),
            bottomLeft: corner(start.bottomLeft, end.bottomLeft, facing: -1, -1))
        return quad.pinchedBehind(dx: dx, dy: dy, by: Self.progress(age: age, duration: duration * Self.lag(0)))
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
