import AppKit

extension Motion {
    enum Showcase {
        static let departure: CFTimeInterval = 0.2
        static let assembly: CFTimeInterval = 0.44
        static let progress: CFTimeInterval = 0.38
        static let actionLift: CFTimeInterval = 0.32
        static let actionPress: CFTimeInterval = 0.09
        static let actionGlow: CFTimeInterval = 0.4

        static func dissolve(_ window: NSWindow, completion: @escaping () -> Void) {
            guard !Motion.isReduceMotionEnabled() else { return completion() }
            NSAnimationContext.runAnimationGroup(
                { context in
                    context.duration = departure
                    context.timingFunction = Motion.easeOutTiming
                    window.animator().alphaValue = 0
                },
                completionHandler: Motion.landing(completion))
        }

        static func assemble(_ view: NSView, from offset: CGFloat) {
            guard !Motion.isReduceMotionEnabled(), let layer = view.layer else { return }
            let rise = CABasicAnimation(keyPath: "transform.translation.y")
            rise.fromValue = offset
            rise.toValue = 0
            rise.duration = assembly
            rise.timingFunction = Motion.landingTiming
            layer.add(rise, forKey: "showcase.assembly")
        }
    }
}
