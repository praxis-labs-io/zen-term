import AppKit

extension Motion {
    enum FloatFlight {
        case show, hide, swapIn, swapOut

        var isArrival: Bool { self == .show || self == .swapIn }

        var duration: CFTimeInterval {
            switch self {
            case .show: 0.300
            case .hide: 0.205
            case .swapIn: 0.410
            case .swapOut: 0.340
            }
        }

        var delay: CFTimeInterval { self == .swapIn ? 0.025 : 0 }

        fileprivate static let anchoredEntranceOpacity: Float = 0.8
        fileprivate static let anchoredEntranceFade: CFTimeInterval = 0.070
        fileprivate static let anchoredExitFade: CFTimeInterval = 0.035
        fileprivate static let animationKey = "floatFlight"

        fileprivate func timing(anchored: Bool) -> CAMediaTimingFunction {
            switch self {
            case .show where anchored: CAMediaTimingFunction(controlPoints: 0.38, 0.10, 0.25, 1)
            case .hide where anchored: CAMediaTimingFunction(controlPoints: 0.22, 0.12, 0.62, 1)
            case .show: CAMediaTimingFunction(controlPoints: 0.18, 0.86, 0.26, 1)
            case .hide: CAMediaTimingFunction(controlPoints: 0.44, 0, 0.74, 0.38)
            case .swapIn, .swapOut: CAMediaTimingFunction(controlPoints: 0.32, 0, 0.2, 1)
            }
        }

        fileprivate func fade(_ animation: CABasicAnimation, anchored: Bool, delay: CFTimeInterval) {
            animation.beginTime = delay
            animation.duration = duration
            animation.timingFunction = timing(anchored: anchored)
            guard anchored else { return }
            switch self {
            case .show:
                animation.duration = Self.anchoredEntranceFade
                animation.timingFunction = Motion.easeOutTiming
            case .hide:
                animation.beginTime += duration - Self.anchoredExitFade
                animation.duration = Self.anchoredExitFade
                animation.timingFunction = CAMediaTimingFunction(name: .easeIn)
            case .swapIn, .swapOut: break
            }
        }

        struct Pose {
            let frame: CGRect
            let opacity: Float
        }

        static func cancel(on view: NSView) {
            if let layer = view.layer { Motion.cancel(layer, keyPath: animationKey) }
        }

        static func isRunning(on view: NSView) -> Bool {
            view.layer.map { Motion.isRunning(on: $0, keyPath: animationKey) } ?? false
        }

        static func presentation(of view: NSView) -> Pose? {
            guard isRunning(on: view), let parent = view.superview,
                let shown = view.layer?.presentation()
            else { return nil }
            return Pose(frame: parent.convert(shown.frame, to: nil), opacity: shown.opacity)
        }
    }

    static func floatFlight(
        _ view: NSView, home: CGRect?, phase: FloatFlight, resuming: FloatFlight.Pose? = nil,
        completion: (() -> Void)? = nil
    ) {
        guard !isReduceMotionEnabled(), let layer = view.layer else {
            completion?()
            return
        }
        let appearing = phase.isArrival
        let from = resuming ?? FloatFlight.presentation(of: view)
        let hidden = floatTransform(view, layer: layer, destination: home)
        let endTransform = appearing ? CATransform3DIdentity : hidden
        let endOpacity: Float = appearing ? 1 : 0
        let start =
            from.map { floatTransform(view, layer: layer, destination: $0.frame) }
            ?? (appearing ? hidden : CATransform3DIdentity)
        let transform = CABasicAnimation(keyPath: "transform")
        transform.fromValue = NSValue(caTransform3D: start)
        transform.toValue = NSValue(caTransform3D: endTransform)
        let fade = CABasicAnimation(keyPath: "opacity")
        let entranceOpacity = phase == .show && home != nil ? FloatFlight.anchoredEntranceOpacity : 0
        fade.fromValue = from?.opacity ?? (appearing ? entranceOpacity : 1)
        fade.toValue = endOpacity
        let delay = resuming == nil ? phase.delay : 0
        transform.beginTime = delay
        transform.fillMode = .backwards
        transform.duration = phase.duration
        transform.timingFunction = phase.timing(anchored: home != nil)
        fade.fillMode = .backwards
        phase.fade(fade, anchored: home != nil, delay: delay)
        let group = CAAnimationGroup()
        group.animations = [transform, fade]
        group.duration = delay + phase.duration
        run(completion: completion) {
            CATransaction.setDisableActions(true)
            layer.transform = endTransform
            layer.opacity = endOpacity
            layer.add(group, forKey: key(FloatFlight.animationKey))
        }
    }

    private static func floatTransform(_ view: NSView, layer: CALayer, destination: CGRect?) -> CATransform3D {
        let rest = view.frame
        let target =
            destination.flatMap { view.superview?.convert($0, from: nil) }
            ?? rest.insetBy(dx: rest.width * (1 - entranceScale) / 2, dy: rest.height * (1 - entranceScale) / 2)
        guard rest.width > 0, rest.height > 0 else { return CATransform3DIdentity }
        let sx = target.width / rest.width
        let sy = target.height / rest.height
        let anchor = layer.anchorPoint
        let dx = target.midX - rest.midX + (anchor.x - 0.5) * (target.width - rest.width)
        let dy = target.midY - rest.midY + (anchor.y - 0.5) * (target.height - rest.height)
        return CATransform3DScale(CATransform3DMakeTranslation(dx, dy, 0), sx, sy, 1)
    }
}
