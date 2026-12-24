import AppKit

extension Motion {
    enum PaneSlide {
        private static let animation = "paneSlide"
        static let travelDuration: CFTimeInterval = 0.240
        static let settleDuration: CFTimeInterval = 0.110

        static func visibleFrame(of slot: NSView) -> CGRect {
            guard let layer = slot.layer, Motion.isRunning(on: layer, keyPath: animation) else { return slot.frame }
            return layer.presentation()?.frame ?? slot.frame
        }

        static func move(_ slot: NSView, from start: CGRect, lifted: Bool) {
            let end = slot.frame
            guard !start.isEmpty, !end.isEmpty, start != end, let layer = slot.layer else { return }
            if lifted {
                let travel = Motion.paneArrival(from: start, to: end, anchor: layer.anchorPoint)
                let front = CABasicAnimation(keyPath: "zPosition")
                front.fromValue = 1
                front.toValue = 1
                front.duration = travel.duration
                let group = CAAnimationGroup()
                group.animations = [travel, front]
                group.duration = travel.duration
                layer.add(group, forKey: Motion.key(animation))
            } else {
                let travel = CABasicAnimation(keyPath: "transform")
                travel.fromValue = NSValue(
                    caTransform3D: Motion.floatTransform(end, destination: start, anchor: layer.anchorPoint))
                travel.toValue = NSValue(caTransform3D: CATransform3DIdentity)
                travel.duration = travelDuration
                travel.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                layer.add(travel, forKey: Motion.key(animation))
            }
        }
    }
}
