import AppKit

extension Motion {
    enum FramePath {
        static let overshoot: CGFloat = 1.012
        private static let samples = 24

        static func transform(_ rest: CGRect, to destination: CGRect, anchor: CGPoint) -> CATransform3D {
            guard rest.width > 0, rest.height > 0 else { return CATransform3DIdentity }
            let sx = destination.width / rest.width
            let sy = destination.height / rest.height
            let dx = destination.midX - rest.midX + (anchor.x - 0.5) * (destination.width - rest.width)
            let dy = destination.midY - rest.midY + (anchor.y - 0.5) * (destination.height - rest.height)
            return CATransform3DScale(CATransform3DMakeTranslation(dx, dy, 0), sx, sy, 1)
        }

        static func arrival(
            from start: CGRect, to end: CGRect, rest: CGRect, anchor: CGPoint,
            travel: CFTimeInterval, settle: CFTimeInterval
        ) -> CAKeyframeAnimation {
            let peak = CGFloat(travel / (travel + settle))
            return keyframes(rest: rest, anchor: anchor, duration: travel + settle, adding: peak) { time in
                let approach = smoothstep(min(1, time / peak))
                let landing = smoothstep(max(0, (time - peak) / (1 - peak)))
                let width = lerp(lerp(start.width, end.width * overshoot, approach), end.width, landing)
                let height = lerp(lerp(start.height, end.height * overshoot, approach), end.height, landing)
                return CGRect(
                    x: lerp(start.midX, end.midX, approach) - width / 2,
                    y: lerp(start.midY, end.midY, approach) - height / 2,
                    width: width, height: height)
            }
        }

        static func keyframes(
            rest: CGRect, anchor: CGPoint, duration: CFTimeInterval, adding peak: CGFloat? = nil,
            frame: (CGFloat) -> CGRect
        ) -> CAKeyframeAnimation {
            let path = CAKeyframeAnimation(keyPath: "transform")
            var times = (0...samples).map { CGFloat($0) / CGFloat(samples) }
            if let peak {
                times.append(peak)
                times.sort()
            }
            path.keyTimes = times.map { NSNumber(value: Double($0)) }
            path.values = times.map { NSValue(caTransform3D: transform(rest, to: frame($0), anchor: anchor)) }
            path.duration = duration
            return path
        }

        static func smoothstep(_ t: CGFloat) -> CGFloat { t * t * (3 - 2 * t) }

        static func lerp(_ a: CGFloat, _ b: CGFloat, _ progress: CGFloat) -> CGFloat { a + (b - a) * progress }
    }
}
