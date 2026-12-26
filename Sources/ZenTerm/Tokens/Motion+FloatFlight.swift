import AppKit

extension Motion {
    enum FloatFlight {
        case show, hide, swapIn, swapOut

        var isArrival: Bool { self == .show || self == .swapIn }

        var duration: CFTimeInterval {
            if Motion.style == .optimized {
                return switch self {
                case .show, .swapIn: FramePath.floatDuration
                case .hide: Motion.leaveDuration
                case .swapOut: Motion.fadeDuration
                }
            }
            return switch self {
            case .show, .swapIn: Motion.pageSlideDuration + Self.settleDuration
            case .hide: 0.205
            case .swapOut: 0.120
            }
        }

        fileprivate static let entranceOpacity: Float = 0.8
        fileprivate static let entranceFade: CFTimeInterval = 0.070
        fileprivate static let exitFade: CFTimeInterval = 0.035
        fileprivate static let recession: CGFloat = 0.96
        fileprivate static let settleDuration: CFTimeInterval = 0.130
        fileprivate static let bendFraction: CGFloat = 0.07
        fileprivate static let animationKey = "floatFlight"

        struct Pose {
            let frame: CGRect
            let opacity: Float
        }

        static func cancel(on view: NSView) {
            if let layer = view.layer { Motion.cancel(layer, keyPath: animationKey) }
        }

        static func springResume(on view: NSView) -> (transform: CATransform3D, opacity: Float)? {
            guard let layer = view.layer, Motion.isRunning(on: layer, keyPath: animationKey) else { return nil }
            let state = layer.presentation().map { ($0.transform, $0.opacity) }
            cancel(on: view)
            return state
        }

        static func isRunning(on view: NSView) -> Bool {
            guard let layer = view.layer else { return false }
            return Motion.isRunning(on: layer, keyPath: animationKey)
                || Motion.isRunning(on: layer, keyPath: "transform")
        }

        static func presentation(of view: NSView) -> Pose? {
            guard isRunning(on: view), let parent = view.superview,
                let shown = view.layer?.presentation()
            else { return nil }
            return Pose(frame: parent.convert(shown.frame, to: nil), opacity: shown.opacity)
        }

        fileprivate func path(
            from start: CGRect, to end: CGRect, rest: CGRect, anchor: CGPoint
        ) -> CAKeyframeAnimation {
            if isArrival, Motion.style == .optimized {
                return FramePath.touchdown(from: start, to: end, rest: rest, anchor: anchor)
            }
            if isArrival {
                return FramePath.arrival(
                    from: start, to: end, rest: rest, anchor: anchor,
                    travel: Motion.pageSlideDuration, settle: Self.settleDuration)
            }
            let dx = end.midX - start.midX
            let dy = end.midY - start.midY
            let distance = hypot(dx, dy)
            let bend = self == .hide ? min(distance * Self.bendFraction, ChromeMetrics.Spacing.s24) : 0
            let bendX = distance > 0 ? -dy / distance * bend : 0
            let bendY = distance > 0 ? dx / distance * bend : 0
            return FramePath.keyframes(rest: rest, anchor: anchor, duration: duration) { t in
                let progress =
                    Motion.style == .optimized
                    ? FramePath.landing(t) : self == .hide ? FramePath.smoothstep(t) : t * (2 - t)
                let offset = sin(.pi * progress)
                return CGRect(
                    x: FramePath.lerp(start.minX, end.minX, progress) + bendX * offset,
                    y: FramePath.lerp(start.minY, end.minY, progress) + bendY * offset,
                    width: FramePath.lerp(start.width, end.width, progress),
                    height: FramePath.lerp(start.height, end.height, progress))
            }
        }
    }

    static func floatFlight(
        _ view: NSView, home: CGRect?, phase: FloatFlight, resuming: FloatFlight.Pose? = nil,
        completion: (() -> Void)? = nil
    ) {
        guard !isReduceMotionEnabled(), let layer = view.layer, let parent = view.superview else {
            completion?()
            return
        }
        let rest = view.frame
        let from = resuming ?? FloatFlight.presentation(of: view)
        let resumed = from.map { parent.convert($0.frame, from: nil) }
        let anchor = layer.anchorPoint
        guard let destination = home.map({ parent.convert($0, from: nil) }) ?? (phase == .swapOut ? rest : nil) else {
            let pose = resumed.map { (FramePath.transform(rest, to: $0, anchor: anchor), from?.opacity ?? 1) }
            FloatFlight.cancel(on: view)
            springScaleFade(view, appearing: phase.isArrival, resuming: pose, completion: completion)
            return
        }
        let start = resumed ?? (phase.isArrival ? destination : rest)
        let end: CGRect
        switch phase {
        case .show, .swapIn: end = rest
        case .hide: end = destination
        case .swapOut:
            let inset = (1 - FloatFlight.recession) / 2
            end = start.insetBy(dx: start.width * inset, dy: start.height * inset)
        }
        let endOpacity: Float = phase.isArrival ? 1 : 0
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = from?.opacity ?? (phase.isArrival ? FloatFlight.entranceOpacity : 1)
        fade.toValue = endOpacity
        fade.fillMode = .backwards
        switch phase {
        case .show, .swapIn:
            fade.duration = FloatFlight.entranceFade
            fade.timingFunction = easeOutTiming
        case .hide:
            fade.beginTime = phase.duration - FloatFlight.exitFade
            fade.duration = FloatFlight.exitFade
            fade.timingFunction = style == .optimized ? easeOutTiming : CAMediaTimingFunction(name: .easeIn)
        case .swapOut:
            fade.duration = phase.duration
            fade.timingFunction = easeOutTiming
        }
        let group = CAAnimationGroup()
        group.animations = [phase.path(from: start, to: end, rest: rest, anchor: anchor), fade]
        group.duration = phase.duration
        run(completion: completion) {
            CATransaction.setDisableActions(true)
            cancel(layer, keyPath: "transform")
            cancel(layer, keyPath: "opacity")
            layer.transform = FramePath.transform(rest, to: end, anchor: anchor)
            layer.opacity = endOpacity
            layer.add(group, forKey: key(FloatFlight.animationKey))
        }
    }

}
