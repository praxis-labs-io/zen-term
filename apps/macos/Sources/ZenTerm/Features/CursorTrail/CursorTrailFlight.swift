import Foundation

// One trip of the cursor: the edge facing the way it moves is there at once, and the corners behind catch up.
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

    // In lines. A trail for each typed character flashes, and keeps the window server drawing between keys.
    private static let shortestMove: CGFloat = 1.5

    let start: Quad
    let target: CGRect
    let lineHeight: CGFloat
    let began: TimeInterval
    let duration: TimeInterval

    init?(from start: Quad, to target: CGRect, lineHeight: CGFloat, at began: TimeInterval, duration: TimeInterval) {
        let end = Quad(target).center
        let moved = hypot(end.x - start.center.x, end.y - start.center.y)
        guard moved > lineHeight * Self.shortestMove else { return nil }
        self.start = start
        self.target = target
        self.lineHeight = lineHeight
        self.began = began
        self.duration = duration
    }

    // The edge that looks wider across the path leads, so a steep diagonal does not narrow to a sliver.
    private var isLedBySide: Bool {
        let end = Quad(target).center
        return abs(end.x - start.center.x) * target.height > abs(end.y - start.center.y) * target.width
    }

    func quad(at time: TimeInterval) -> Quad {
        let end = Quad(target)
        let dx = Self.sign(end.center.x - start.center.x)
        let dy = Self.sign(end.center.y - start.center.y)
        let age = time - began
        let isLedBySide = isLedBySide
        func corner(_ from: CGPoint, _ to: CGPoint, facing x: CGFloat, _ y: CGFloat) -> CGPoint {
            let isLeading = isLedBySide ? x == dx : y == dy
            let lag = isLeading ? 0 : Self.lag(x * dx + y * dy)
            let progress = Self.progress(age: age, duration: duration * lag)
            return CGPoint(x: from.x + (to.x - from.x) * progress, y: from.y + (to.y - from.y) * progress)
        }
        return Quad(
            topLeft: corner(start.topLeft, end.topLeft, facing: -1, 1),
            topRight: corner(start.topRight, end.topRight, facing: 1, 1),
            bottomRight: corner(start.bottomRight, end.bottomRight, facing: 1, -1),
            bottomLeft: corner(start.bottomLeft, end.bottomLeft, facing: -1, -1))
    }

    // A turn keeps only the trail's length along the new path, so a tall trail does not sweep a wide shape sideways.
    func handoff(of shown: Quad, to next: CGRect) -> Quad {
        let cursor = Quad(target)
        let end = Quad(next).center
        let path = CGVector(dx: end.x - cursor.center.x, dy: end.y - cursor.center.y)
        let length = hypot(path.dx, path.dy)
        guard length > lineHeight * Self.shortestMove else { return shown }
        func trailing(_ shown: CGPoint, _ corner: CGPoint) -> CGPoint {
            let along = (shown.x - corner.x) * path.dx + (shown.y - corner.y) * path.dy
            let behind = min(0, along / (length * length))
            return CGPoint(x: corner.x + path.dx * behind, y: corner.y + path.dy * behind)
        }
        return Quad(
            topLeft: trailing(shown.topLeft, cursor.topLeft),
            topRight: trailing(shown.topRight, cursor.topRight),
            bottomRight: trailing(shown.bottomRight, cursor.bottomRight),
            bottomLeft: trailing(shown.bottomLeft, cursor.bottomLeft))
    }

    // The middle of the blunt edge behind a straight move, or nil for a diagonal one, whose tail is a point.
    func bluntTail(at time: TimeInterval) -> CGPoint? {
        let end = Quad(target).center
        let quad = quad(at: time)
        func middle(_ one: CGPoint, _ other: CGPoint) -> CGPoint {
            CGPoint(x: (one.x + other.x) / 2, y: (one.y + other.y) / 2)
        }
        switch (Self.sign(end.x - start.center.x), Self.sign(end.y - start.center.y)) {
        case (1, 0): return middle(quad.topLeft, quad.bottomLeft)
        case (-1, 0): return middle(quad.topRight, quad.bottomRight)
        case (0, 1): return middle(quad.bottomLeft, quad.bottomRight)
        case (0, -1): return middle(quad.topLeft, quad.topRight)
        default: return nil
        }
    }

    // The share of the duration a corner behind the leading edge takes, from how far it faces along the move.
    private static func lag(_ facing: CGFloat) -> Double {
        facing < 0 ? 1 : 0.5
    }

    // Circular ease out, the curve the `cursor_warp` shader uses.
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
