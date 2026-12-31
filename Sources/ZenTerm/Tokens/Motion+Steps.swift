import AppKit

// How a pair of onboarding cards gives way to the next one.
extension Motion {
    enum Steps {
        enum Turn {
            // In the direction of travel: on brings the next pair from the right.
            case on, back

            fileprivate var side: CGFloat { self == .on ? 1 : -1 }
        }

        static let fade: CFTimeInterval = 0.15
        static let clearing: CFTimeInterval = 0.12
        static let entrance: CFTimeInterval = 0.06
        static let following: CFTimeInterval = 0.05
        // The light's pull, in the same units as `BrandLight`.
        static let lightPull = 3.0
        private static let away: CGFloat = 150
        private static let gone: CGFloat = 60
        private static let awayScale: CGFloat = 1.02
        private static let goneScale: CGFloat = 0.95
        private static let stiffness: CGFloat = 324
        private static let damping: CGFloat = 28.8
        private static let moveKey = Motion.key("step.move")
        private static let fadeKey = Motion.key("step.fade")

        static func isMoving(_ layer: CALayer) -> Bool { layer.animation(forKey: moveKey) != nil }

        // `order` is the card's place behind the one that leads. The pose lives in the animation, since AppKit resets
        // a backing layer's transform on its next layout.
        static func arrive(_ layer: CALayer, _ turn: Turn, order: Int) {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.fillMode = .backwards
            guard !Motion.isReduceMotionEnabled() else {
                fade.duration = Self.fade
                fade.timingFunction = Motion.easeOutTiming
                layer.add(fade, forKey: fadeKey)
                return
            }
            let now = layer.convertTime(CACurrentMediaTime(), from: nil)
            let start = now + entrance + following * CFTimeInterval(order)
            fade.duration = clearing
            fade.timingFunction = Motion.easeOutTiming
            fade.beginTime = start
            let move = CASpringAnimation(keyPath: "transform")
            move.stiffness = stiffness
            move.damping = damping
            move.duration = move.settlingDuration
            move.fromValue = NSValue(caTransform3D: pose(turn.side * away, awayScale, in: layer.bounds))
            move.toValue = NSValue(caTransform3D: CATransform3DIdentity)
            move.fillMode = .backwards
            move.beginTime = start
            layer.add(move, forKey: moveKey)
            layer.add(fade, forKey: fadeKey)
        }

        // Leaves from where the layer is drawn, so a card caught on its way in turns around there.
        static func leave(_ layer: CALayer, _ turn: Turn) {
            let shown = layer.presentation()
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = shown?.opacity ?? 0
            fade.toValue = 0
            let move = CABasicAnimation(keyPath: "transform")
            move.fromValue = NSValue(caTransform3D: shown?.transform ?? CATransform3DIdentity)
            move.toValue = NSValue(caTransform3D: pose(-turn.side * gone, goneScale, in: layer.bounds))
            let isReduced = Motion.isReduceMotionEnabled()
            for animation in [fade, move] {
                animation.duration = isReduced ? Self.fade : clearing
                animation.timingFunction = Motion.easeOutTiming
                animation.fillMode = .forwards
                animation.isRemovedOnCompletion = false
            }
            layer.add(fade, forKey: fadeKey)
            if isReduced { layer.removeAnimation(forKey: moveKey) } else { layer.add(move, forKey: moveKey) }
        }

        private static func pose(_ shift: CGFloat, _ scale: CGFloat, in bounds: CGRect) -> CATransform3D {
            CATransform3DConcat(Motion.centeredScale(scale, in: bounds), CATransform3DMakeTranslation(shift, 0, 0))
        }
    }
}
