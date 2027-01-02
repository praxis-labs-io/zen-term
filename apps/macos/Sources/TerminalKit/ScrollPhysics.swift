import CoreGraphics
import Foundation

// Moves a scroll position the way AppKit's own scroll views do. Offsets are points from the top of the content.
struct ScrollPhysics {
    struct Extent: Equatable {
        // The lowest the viewport's top can sit without stretching.
        var limit: CGFloat
        var viewport: CGFloat

        func clamped(_ offset: CGFloat) -> CGFloat { min(max(offset, 0), max(limit, 0)) }
    }

    // Sampled from AppKit on macOS 27: its trackpad stretch coefficient, and its settle's reach and decay per second.
    private static let stretchCoefficient: CGFloat = 0.075
    private static let bounceReach: CGFloat = 0.31
    private static let bounceDecay: CGFloat = 12.5

    private static let glideTimeConstant: TimeInterval = 0.055
    private static let restingDistance: CGFloat = 0.25
    private static let longestEventGap: TimeInterval = 0.1
    // A trackpad reports 120 times a second, but the first event of a coast lands right behind the lift.
    private static let reportInterval: TimeInterval = 1.0 / 120

    private struct Bounce {
        var stretch: CGFloat
        var velocity: CGFloat
        var began: TimeInterval
    }

    private var bounce: Bounce?
    private var glide: (remaining: CGFloat, stepped: TimeInterval)?
    private var velocity: CGFloat = 0
    private var lastMove: TimeInterval?
    private var ignoresCoast = false

    var isMoving: Bool { bounce != nil || glide != nil }

    // A finger on the trackpad holds the content where it is.
    mutating func touch() {
        stop()
        ignoresCoast = false
        velocity = 0
        lastMove = nil
    }

    mutating func stop() {
        bounce = nil
        glide = nil
    }

    mutating func drag(by delta: CGFloat, from offset: CGFloat, in extent: Extent, at time: TimeInterval) -> CGFloat {
        stop()
        track(delta, at: time)
        return Self.stretched(Self.unstretched(offset, in: extent) + delta, in: extent)
    }

    mutating func release(at offset: CGFloat, in extent: Extent, at time: TimeInterval) {
        let stretch = offset - extent.clamped(offset)
        guard stretch != 0 else { return }
        startBounce(stretch: stretch, velocity: 0, at: time)
    }

    // The coast that runs into an end spends its speed on one overshoot, and the rest of it is dropped.
    mutating func coast(by delta: CGFloat, from offset: CGFloat, in extent: Extent, at time: TimeInterval) -> CGFloat {
        guard !ignoresCoast else { return offset }
        track(delta, at: time)
        let next = offset + delta
        let inside = extent.clamped(next)
        guard next != inside else { return next }
        startBounce(stretch: 0, velocity: velocity, at: time)
        return inside
    }

    mutating func wheel(by delta: CGFloat, at time: TimeInterval) {
        bounce = nil
        glide = ((glide?.remaining ?? 0) + delta, glide?.stepped ?? time)
    }

    mutating func step(from offset: CGFloat, in extent: Extent, at time: TimeInterval) -> CGFloat {
        if let bounce { return step(bounce, from: offset, in: extent, at: time) }
        if let glide { return step(glide, from: offset, in: extent, at: time) }
        return offset
    }

    private mutating func step(
        _ bounce: Bounce, from offset: CGFloat, in extent: Extent, at time: TimeInterval
    ) -> CGFloat {
        let end = extent.clamped(offset)
        let isPastTop = bounce.stretch < 0 || (bounce.stretch == 0 && bounce.velocity < 0)
        guard isPastTop ? end == 0 : end == max(extent.limit, 0) else {
            self.bounce = nil
            return offset
        }
        let elapsed = CGFloat(max(0, time - bounce.began))
        let stretch =
            (bounce.stretch + bounce.velocity * elapsed * Self.bounceReach) * exp(-elapsed * Self.bounceDecay)
        let isPastPeak = bounce.velocity == 0 || elapsed > 1 / Self.bounceDecay
        guard !isPastPeak || abs(stretch) > Self.restingDistance else {
            self.bounce = nil
            return end
        }
        return end + stretch
    }

    private mutating func step(
        _ glide: (remaining: CGFloat, stepped: TimeInterval), from offset: CGFloat, in extent: Extent,
        at time: TimeInterval
    ) -> CGFloat {
        let share = 1 - exp(-max(0, time - glide.stepped) / Self.glideTimeConstant)
        let isLast = abs(glide.remaining) * (1 - share) < Self.restingDistance
        let move = isLast ? glide.remaining : glide.remaining * share
        let next = offset + move
        let inside = extent.clamped(next)
        self.glide = isLast || next != inside ? nil : (glide.remaining - move, time)
        return inside
    }

    private mutating func startBounce(stretch: CGFloat, velocity: CGFloat, at time: TimeInterval) {
        glide = nil
        ignoresCoast = true
        bounce = Bounce(stretch: stretch, velocity: velocity, began: time)
    }

    private mutating func track(_ delta: CGFloat, at time: TimeInterval) {
        defer { lastMove = time }
        guard let lastMove, time - lastMove < Self.longestEventGap else { return }
        let sample = delta / CGFloat(max(time - lastMove, Self.reportInterval))
        velocity = velocity == 0 ? sample : velocity * 0.6 + sample * 0.4
    }

    private static func stretched(_ offset: CGFloat, in extent: Extent) -> CGFloat {
        let end = extent.clamped(offset)
        let pull = abs(offset - end) * stretchCoefficient
        guard pull > 0, extent.viewport > 0 else { return end }
        let stretch = pull * extent.viewport / (extent.viewport + pull)
        return offset < end ? end - stretch : end + stretch
    }

    private static func unstretched(_ offset: CGFloat, in extent: Extent) -> CGFloat {
        let end = extent.clamped(offset)
        let stretch = abs(offset - end)
        guard stretch > 0, stretch < extent.viewport else { return end }
        let pull = stretch * extent.viewport / (extent.viewport - stretch) / stretchCoefficient
        return offset < end ? end - pull : end + pull
    }
}
