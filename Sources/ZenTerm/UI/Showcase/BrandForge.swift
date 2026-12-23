import AppKit

final class BrandForge {
    private typealias Beat = Motion.Brand
    private let trace = CAShapeLayer()
    private let particles: [Particle]
    let layer = CALayer()

    init() {
        let mark = Self.mark()
        particles = Self.targets(mark).enumerated().map { Particle(index: $0.offset, target: $0.element) }
        layer.bounds = CGRect(x: 0, y: 0, width: 512, height: 512)
        trace.frame = layer.bounds
        trace.path = mark
        trace.fillColor = nil
        trace.lineWidth = ChromeMetrics.Brand.traceWidth
        trace.lineCap = .round
        trace.lineJoin = .round
        // swiftlint:disable:next hand_built_shadow - The mark emits light, not a chrome elevation shadow.
        trace.shadowOpacity = 1
        trace.shadowOffset = .zero
        trace.shadowRadius = ChromeMetrics.Brand.traceGlow
        layer.addSublayer(trace)
        for particle in particles { layer.addSublayer(particle.dot) }
    }

    func tint(_ accent: CGColor, shine: CGColor) {
        trace.strokeColor = accent
        trace.shadowColor = accent
        for (index, particle) in particles.enumerated() {
            particle.dot.backgroundColor = index.isMultiple(of: 5) ? shine : accent
        }
    }

    func draw(_ beat: Motion.Brand, icon: CGRect, canvas: CGSize) {
        layer.isHidden = beat.reduced || beat.age >= 2.28
        guard !layer.isHidden else { return }
        let scale = icon.width / layer.bounds.width
        layer.position = CGPoint(x: icon.midX, y: icon.midY)
        layer.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
        layer.opacity = Float(1 - beat.progress(1.84, 0.44))
        let progress = beat.progress(0.62, 1.19, curve: .trace)
        trace.strokeEnd = min(1, progress / 0.86)
        trace.opacity = Float(Beat.three(progress, 0.86, 0, 0.95, 1))
        let spread = CGSize(width: canvas.width / scale, height: min(440, canvas.height * 0.52) / scale)
        for particle in particles { particle.draw(beat, spread: spread) }
    }

    private struct Particle {
        let dot = CALayer()
        let target: CGPoint
        let side: Double
        let offset: CGPoint
        let delay: Double
        let span: Double
        let brightness: Double

        init(index: Int, target: CGPoint) {
            func seed(_ k: Double) -> Double { 0.5 + 0.5 * sin(Double(index) * k + 31.6) }
            self.target = target
            side = target.x < 256 ? -1 : 1
            offset = CGPoint(x: side * (0.08 + 0.34 * seed(51.29)), y: seed(39.76) - 0.5)
            delay = 0.35 * seed(11.3)
            span = 1.02 + 0.33 * seed(13.17)
            brightness = 0.28 + seed(4.12) * 0.65
            let radius = 2.2 + seed(5.41) * 3.3
            dot.bounds = CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2)
            dot.cornerRadius = radius
        }

        func draw(_ beat: Beat, spread: CGSize) {
            let t = beat.progress(delay, span, curve: .gather)
            let u = min(t / 0.93, 1)
            let dx = offset.x * spread.width
            let dy = offset.y * spread.height
            dot.position = CGPoint(
                x: target.x + Beat.three(u, 0.3 / 0.93, dx, dx * 0.75, 0),
                y: target.y + Beat.three(u, 0.3 / 0.93, dy, dy * 0.74 + side * 80, 0))
            dot.opacity = Float(t < 0.93 ? Beat.three(u, 0.3 / 0.93, 0, brightness, 1) : 1 - (t - 0.93) * 5)
        }
    }

    private static func targets(_ path: CGPath) -> [CGPoint] {
        var segments: [(start: CGPoint, end: CGPoint, length: Double)] = []
        var previous = CGPoint.zero
        path.flattened(threshold: 0.2).applyWithBlock { element in
            let point = element.pointee.points[0]
            let length = hypot(point.x - previous.x, point.y - previous.y)
            if element.pointee.type == .addLineToPoint && length > 0 { segments.append((previous, point, length)) }
            previous = point
        }
        let count = 164
        let stride = segments.reduce(0) { $0 + $1.length } / Double(count)
        var remaining = 0.0
        var points: [CGPoint] = []
        for (start, end, length) in segments {
            while remaining < length && points.count < count {
                let t = remaining / length
                points.append(CGPoint(x: Beat.mix(start.x, end.x, t), y: Beat.mix(start.y, end.y, t)))
                remaining += stride
            }
            remaining -= length
        }
        return points
    }

    private static func mark() -> CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 162, y: 360))
        path.addLine(to: CGPoint(x: 189, y: 363))
        path.addLine(to: CGPoint(x: 337, y: 363))
        path.addQuadCurve(to: CGPoint(x: 359, y: 338), control: CGPoint(x: 370, y: 363))
        path.addLine(to: CGPoint(x: 260, y: 162))
        path.addQuadCurve(to: CGPoint(x: 272, y: 149), control: CGPoint(x: 255, y: 149))
        path.addLine(to: CGPoint(x: 344, y: 149))
        path.addQuadCurve(to: CGPoint(x: 352, y: 163), control: CGPoint(x: 363, y: 149))
        path.addLine(to: CGPoint(x: 300, y: 217))
        path.move(to: CGPoint(x: 258, y: 159))
        path.addLine(to: CGPoint(x: 258, y: 257))
        path.addLine(to: CGPoint(x: 184, y: 183))
        path.addQuadCurve(to: CGPoint(x: 163, y: 193), control: CGPoint(x: 163, y: 166))
        path.addLine(to: CGPoint(x: 163, y: 254))
        path.addQuadCurve(to: CGPoint(x: 177, y: 281), control: CGPoint(x: 163, y: 269))
        path.addLine(to: CGPoint(x: 258, y: 363))
        path.move(to: CGPoint(x: 214, y: 318))
        path.addLine(to: CGPoint(x: 155, y: 318))
        path.addQuadCurve(to: CGPoint(x: 153, y: 331), control: CGPoint(x: 144, y: 319))
        path.addLine(to: CGPoint(x: 179, y: 358))
        path.addQuadCurve(to: CGPoint(x: 191, y: 363), control: CGPoint(x: 183, y: 363))
        path.move(to: CGPoint(x: 258, y: 257))
        path.addLine(to: CGPoint(x: 355, y: 354))
        return path
    }
}
