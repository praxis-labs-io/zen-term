import AppKit

extension Motion {
    enum FramePath {
        static let overshoot: CGFloat = 1.012
        static let cardDuration: CFTimeInterval = 0.25
        static let floatDuration: CFTimeInterval = 0.32
        private static let floatOvershoot: CGFloat = 1.025
        private static let samples = 24

        static func transform(_ rest: CGRect, to destination: CGRect, anchor: CGPoint) -> CATransform3D {
            guard rest.width > 0, rest.height > 0 else { return CATransform3DIdentity }
            let sx = destination.width / rest.width
            let sy = destination.height / rest.height
            let dx = destination.midX - rest.midX + (anchor.x - 0.5) * (destination.width - rest.width)
            let dy = destination.midY - rest.midY + (anchor.y - 0.5) * (destination.height - rest.height)
            return CATransform3DScale(CATransform3DMakeTranslation(dx, dy, 0), sx, sy, 1)
        }

        // A float reaches its place a little large, then sets down, so the landing shows once the travel is over.
        static func touchdown(
            from start: CGRect, to end: CGRect, rest: CGRect, anchor: CGPoint
        ) -> CAKeyframeAnimation {
            let travel = CGFloat(Motion.pageSlideDuration / floatDuration)
            return keyframes(rest: rest, anchor: anchor, duration: floatDuration) { time in
                let progress = landing(min(1, time / travel))
                let height = sin(.pi * pow(time, 0.75))
                return swollen(from: start, to: end, progress, by: 1 + (floatOvershoot - 1) * height * height)
            }
        }

        static func card(
            from start: CGRect, to end: CGRect, rest: CGRect, anchor: CGPoint
        ) -> CAKeyframeAnimation {
            keyframes(rest: rest, anchor: anchor, duration: cardDuration) { time in
                swollen(from: start, to: end, landing(time), by: 1 + (overshoot - 1) * sin(.pi * time))
            }
        }

        private static func swollen(
            from start: CGRect, to end: CGRect, _ progress: CGFloat, by swell: CGFloat
        ) -> CGRect {
            let width = lerp(start.width, end.width, progress) * swell
            let height = lerp(start.height, end.height, progress) * swell
            return CGRect(
                x: lerp(start.midX, end.midX, progress) - width / 2,
                y: lerp(start.midY, end.midY, progress) - height / 2, width: width, height: height)
        }

        static func keyframes(
            rest: CGRect, anchor: CGPoint, duration: CFTimeInterval, frame: (CGFloat) -> CGRect
        ) -> CAKeyframeAnimation {
            let path = CAKeyframeAnimation(keyPath: "transform")
            let times = (0...samples).map { CGFloat($0) / CGFloat(samples) }
            path.keyTimes = times.map { NSNumber(value: Double($0)) }
            path.values = times.map { NSValue(caTransform3D: transform(rest, to: frame($0), anchor: anchor)) }
            path.duration = duration
            return path
        }

        // `landingTiming` as a function, for a path that bends or swells on the way.
        static func landing(_ time: CGFloat) -> CGFloat {
            var points = [Float](repeating: 0, count: 4)
            Motion.landingTiming.getControlPoint(at: 1, values: &points[0])
            Motion.landingTiming.getControlPoint(at: 2, values: &points[2])
            let (x1, y1, x2, y2) = (CGFloat(points[0]), CGFloat(points[1]), CGFloat(points[2]), CGFloat(points[3]))
            func bezier(_ s: CGFloat, _ a: CGFloat, _ b: CGFloat) -> CGFloat {
                3 * (1 - s) * (1 - s) * s * a + 3 * (1 - s) * s * s * b + s * s * s
            }
            var (low, high): (CGFloat, CGFloat) = (0, 1)
            for _ in 0..<24 {
                let middle = (low + high) / 2
                if bezier(middle, x1, x2) < time { low = middle } else { high = middle }
            }
            return time >= 1 ? 1 : bezier((low + high) / 2, y1, y2)
        }

        static func lerp(_ a: CGFloat, _ b: CGFloat, _ progress: CGFloat) -> CGFloat { a + (b - a) * progress }
    }
}
