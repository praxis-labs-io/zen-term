import AppKit

extension Motion {
    enum Palette {
        static var stagger: CFTimeInterval { Motion.paced(0.022, 0.01) }
        static var longestDelay: CFTimeInterval { Motion.paced(0.176, 0.06) }
        static var arrival: CFTimeInterval { Motion.paced(0.24, Motion.pageSlideDuration) }
        private static let key = "palette.arrival"

        static func delay(ofRow order: Int) -> CFTimeInterval { min(Double(order) * stagger, longestDelay) }

        static func arrive(_ view: NSView, order: Int) {
            view.wantsLayer = true
            guard !Motion.isReduceMotionEnabled(), let layer = view.layer else { return }
            let below: CGFloat = view.superview?.isFlipped == true ? 1 : -1
            let slide = CABasicAnimation(keyPath: "transform.translation")
            let offset = NSSize(width: -ChromeMetrics.Spacing.s6, height: below * ChromeMetrics.Spacing.s8)
            slide.fromValue = NSValue(size: offset)
            slide.toValue = NSValue(size: .zero)
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = layer.opacity
            let group = CAAnimationGroup()
            group.animations = [slide, fade]
            group.duration = arrival
            group.timingFunction = Motion.landingTiming
            group.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + delay(ofRow: order)
            group.fillMode = .backwards
            layer.add(group, forKey: key)
        }

        // The old contents leave the way the new rows arrive, up and to the trailing side.
        static func liftAway(_ view: NSView, completion: @escaping () -> Void) {
            guard Motion.style == .optimized else { return Motion.fade(view, to: 0, completion: completion) }
            let above: CGFloat = view.superview?.isFlipped == true ? -1 : 1
            let offset = CGVector(dx: ChromeMetrics.Spacing.s6, dy: above * ChromeMetrics.Spacing.s8)
            Motion.slideFade(
                view, appearing: false, from: offset, duration: Motion.fadeDuration, completion: completion)
        }

        static func dissolveIn(_ view: NSView) {
            view.wantsLayer = true
            guard !Motion.isReduceMotionEnabled(), let layer = view.layer else { return }
            let shown = layer.opacity
            layer.opacity = 0
            Motion.fade(view, to: shown)
        }

        static func settle(_ view: NSView) {
            guard let layer = view.layer else { return }
            layer.removeAnimation(forKey: key)
            Motion.cancel(layer, keyPath: "opacity")
        }

        // A card replaced while it still springs in hands its scale and opacity to the one that takes its place.
        static func continueEntrance(of old: NSView, on new: NSView) {
            guard let layer = old.layer, Motion.isRunning(on: layer, keyPath: "transform"),
                let shown = layer.presentation()
            else { return }
            Motion.springScaleFade(new, appearing: true, resuming: (shown.transform, shown.opacity))
        }
    }
}
