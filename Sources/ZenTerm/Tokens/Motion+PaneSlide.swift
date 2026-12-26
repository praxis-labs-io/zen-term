import AppKit

extension Motion {
    enum PaneSlide {
        private static let movement = "paneSlide"
        private static let lift = "paneLift"

        static func move(_ layer: CALayer, from start: CGRect, lifted: Bool) {
            let end = layer.frame
            guard !start.isEmpty, !end.isEmpty, start != end else { return }
            if lifted {
                let travel = FramePath.card(
                    from: start, to: end, rest: end, anchor: layer.anchorPoint)
                layer.add(travel, forKey: Motion.key(movement))
            } else {
                let travel = CABasicAnimation(keyPath: "transform")
                travel.fromValue = NSValue(
                    caTransform3D: FramePath.transform(end, to: start, anchor: layer.anchorPoint))
                travel.toValue = NSValue(caTransform3D: CATransform3DIdentity)
                travel.duration = FramePath.cardDuration
                travel.timingFunction = Motion.landingTiming
                layer.add(travel, forKey: Motion.key(movement))
            }
        }

        static func raise(_ layer: CALayer) {
            guard let siblings = layer.superlayer?.sublayers, siblings.count > 1 else { return }
            let front = (siblings.map(\.zPosition).max() ?? layer.zPosition) + 1
            let raised = CABasicAnimation(keyPath: "zPosition")
            raised.fromValue = front
            raised.toValue = front
            raised.duration = FramePath.cardDuration
            layer.add(raised, forKey: Motion.key(lift))
        }

        static func cancelMove(_ layer: CALayer) { Motion.cancel(layer, keyPath: movement) }
        static func cancelRaise(_ layer: CALayer) { Motion.cancel(layer, keyPath: lift) }
    }
}
