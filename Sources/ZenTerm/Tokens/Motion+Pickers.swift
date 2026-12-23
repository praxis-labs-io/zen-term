import AppKit

extension Motion {
    enum Pickers {
        static let opening: CFTimeInterval = 0.18
        static let stagger: CFTimeInterval = 0.054
        static let arrival: CFTimeInterval = 0.38
        private static let key = "pickers.arrival"

        static func arrive(_ view: NSView, order: Int, after delay: CFTimeInterval) {
            settle(view)
            guard !Motion.isReduceMotionEnabled() else { return }
            view.wantsLayer = true
            guard let layer = view.layer else { return }
            let below: CGFloat = view.superview?.isFlipped == true ? 1 : -1
            let rise = CABasicAnimation(keyPath: "transform.translation.y")
            rise.fromValue = below * ChromeMetrics.Spacing.s8
            rise.toValue = 0
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            let group = CAAnimationGroup()
            group.animations = [rise, fade]
            group.duration = arrival
            group.timingFunction = Motion.landingTiming
            group.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + delay + Double(order) * stagger
            group.fillMode = .backwards
            layer.add(group, forKey: key)
        }

        static func settle(_ view: NSView) { view.layer?.removeAnimation(forKey: key) }
    }
}
