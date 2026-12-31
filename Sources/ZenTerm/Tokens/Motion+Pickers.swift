import AppKit

extension Motion {
    // Onboarding's example pickers.
    enum Pickers {
        static let opening: CFTimeInterval = 0.18
        private static let openingScale: CGFloat = 0.98

        // One picker taking another's place on the same card, which stays where it is.
        static func open(_ view: NSView) {
            view.wantsLayer = true
            guard !Motion.isReduceMotionEnabled(), let layer = view.layer else { return }
            let grow = CABasicAnimation(keyPath: "transform")
            grow.fromValue = NSValue(caTransform3D: Motion.centeredScale(openingScale, in: layer.bounds))
            grow.toValue = NSValue(caTransform3D: CATransform3DIdentity)
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            for animation in [grow, fade] {
                animation.duration = opening
                animation.timingFunction = Motion.landingTiming
                layer.add(animation, forKey: Motion.key("pickers.\(animation.keyPath ?? "")"))
            }
        }
    }
}
