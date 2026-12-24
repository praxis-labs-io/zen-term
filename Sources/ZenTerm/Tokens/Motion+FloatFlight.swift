import AppKit

extension Motion {
    enum FloatFlight {
        case show, hide, swapIn, swapOut

        var isArrival: Bool { self == .show || self == .swapIn }

        var duration: CFTimeInterval {
            switch self {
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
        fileprivate static let arrivalOvershoot: CGFloat = 1.012
        fileprivate static let samples = 24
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

        private func arrivedFrame(at time: CGFloat, from start: CGRect, to end: CGRect, peak: CGFloat) -> CGRect {
            let travel = smoothstep(min(1, time / peak))
            let settle = smoothstep(max(0, (time - peak) / (1 - peak)))
            let peakWidth = end.width * Self.arrivalOvershoot
            let peakHeight = end.height * Self.arrivalOvershoot
            let width = lerp(lerp(start.width, peakWidth, travel), end.width, settle)
            let height = lerp(lerp(start.height, peakHeight, travel), end.height, settle)
            let x = lerp(start.midX, end.midX, travel) - width / 2
            let y = lerp(start.midY, end.midY, travel) - height / 2
            return CGRect(x: x, y: y, width: width, height: height)
        }

        fileprivate func path(
            from start: CGRect, to end: CGRect, rest: CGRect, anchor: CGPoint,
            travel: CFTimeInterval = Motion.pageSlideDuration, settle: CFTimeInterval = FloatFlight.settleDuration
        ) -> CAKeyframeAnimation {
            let path = CAKeyframeAnimation(keyPath: "transform")
            let dx = end.midX - start.midX
            let dy = end.midY - start.midY
            let distance = hypot(dx, dy)
            let bend = self == .hide ? min(distance * Self.bendFraction, ChromeMetrics.Spacing.s24) : 0
            let bendX = distance > 0 ? -dy / distance * bend : 0
            let bendY = distance > 0 ? dx / distance * bend : 0
            let total = isArrival ? travel + settle : duration
            let peak = CGFloat(travel / total)
            var times = (0...Self.samples).map { CGFloat($0) / CGFloat(Self.samples) }
            if isArrival {
                times.append(peak)
                times.sort()
            }
            path.keyTimes = times.map { NSNumber(value: Double($0)) }
            path.values = times.map { t in
                if isArrival {
                    let frame = arrivedFrame(at: t, from: start, to: end, peak: peak)
                    return NSValue(caTransform3D: Motion.floatTransform(rest, destination: frame, anchor: anchor))
                }
                let progress = self == .hide ? smoothstep(t) : t * (2 - t)
                let offset = sin(.pi * progress)
                let frame = CGRect(
                    x: lerp(start.minX, end.minX, progress) + bendX * offset,
                    y: lerp(start.minY, end.minY, progress) + bendY * offset,
                    width: lerp(start.width, end.width, progress),
                    height: lerp(start.height, end.height, progress))
                return NSValue(caTransform3D: Motion.floatTransform(rest, destination: frame, anchor: anchor))
            }
            path.duration = total
            return path
        }

        private func smoothstep(_ t: CGFloat) -> CGFloat { t * t * (3 - 2 * t) }

        private func lerp(_ a: CGFloat, _ b: CGFloat, _ progress: CGFloat) -> CGFloat {
            a + (b - a) * progress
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
            let pose = resumed.map { (floatTransform(rest, destination: $0, anchor: anchor), from?.opacity ?? 1) }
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
            fade.timingFunction = CAMediaTimingFunction(name: .easeIn)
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
            layer.transform = floatTransform(rest, destination: end, anchor: anchor)
            layer.opacity = endOpacity
            layer.add(group, forKey: key(FloatFlight.animationKey))
        }
    }

    static func paneArrival(from start: CGRect, to end: CGRect, anchor: CGPoint) -> CAKeyframeAnimation {
        FloatFlight.show.path(
            from: start, to: end, rest: end, anchor: anchor,
            travel: PaneSlide.travelDuration, settle: PaneSlide.settleDuration)
    }

    static func floatTransform(_ rest: CGRect, destination: CGRect, anchor: CGPoint) -> CATransform3D {
        guard rest.width > 0, rest.height > 0 else { return CATransform3DIdentity }
        let sx = destination.width / rest.width
        let sy = destination.height / rest.height
        let dx = destination.midX - rest.midX + (anchor.x - 0.5) * (destination.width - rest.width)
        let dy = destination.midY - rest.midY + (anchor.y - 0.5) * (destination.height - rest.height)
        return CATransform3DScale(CATransform3DMakeTranslation(dx, dy, 0), sx, sy, 1)
    }
}
