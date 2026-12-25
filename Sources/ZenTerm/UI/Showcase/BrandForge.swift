import AppKit

final class BrandForge {
    private typealias Beat = Motion.Brand
    private var strokes: [CAShapeLayer] = []
    private let particles: [Particle]
    private var clearance: Clearance?
    let layer = CALayer()

    init() {
        layer.bounds = CGRect(x: 0, y: 0, width: 512, height: 512)
        var sparks: [Particle] = []
        for (index, path) in Self.mark(scale: ChromeMetrics.Brand.markScale).enumerated() {
            let trace = CAShapeLayer()
            trace.frame = layer.bounds
            trace.path = path
            trace.fillColor = nil
            trace.lineWidth = ChromeMetrics.Brand.traceWidth
            trace.lineCap = .round
            trace.lineJoin = .round
            // swiftlint:disable:next hand_built_shadow - The mark emits light, not a chrome elevation shadow.
            trace.shadowOpacity = 1
            trace.shadowOffset = .zero
            trace.shadowRadius = ChromeMetrics.Brand.traceGlow
            layer.addSublayer(trace)
            strokes.append(trace)
            let points = Self.targets(path)
            for (step, point) in points.enumerated() {
                let arrival = Self.start(index) + Self.span(index) * Double(step) / Double(points.count)
                sparks.append(Particle(index: sparks.count, target: point, arrival: arrival))
            }
        }
        particles = sparks
        for particle in particles { layer.addSublayer(particle.dot) }
    }

    func tint(_ chrome: ChromeTheme) {
        let accent = chrome.accent.nsColor.cgColor
        let shine = (chrome.background.isDark ? chrome.foreground : ChromeThemeDeriver.whiteGlyph).nsColor.cgColor
        clearance = chrome.background.isDark ? nil : ShowcaseResources.current?.clearance
        for trace in strokes {
            trace.strokeColor = accent
            trace.shadowColor = accent
        }
        for (index, particle) in particles.enumerated() {
            particle.dot.backgroundColor = index.isMultiple(of: 5) ? shine : accent
        }
    }

    func draw(_ beat: Motion.Brand, icon: CALayer, canvas: CGSize) {
        layer.isHidden = beat.reduced || beat.age >= 2.28
        guard !layer.isHidden else { return }
        let scale = align(with: icon)
        layer.opacity = Float(1 - beat.progress(1.84, 0.44))
        for (index, trace) in strokes.enumerated() {
            let progress = beat.progress(Self.start(index), Self.span(index))
            trace.strokeEnd = progress
            trace.opacity = Float(beat.progress(Self.start(index), 0.36))
            let width = Beat.mix(
                ChromeMetrics.Brand.traceWidth, ChromeMetrics.Brand.markWidth, beat.progress(1.58, 0.38))
            trace.lineWidth = width * Beat.mix(0.28, 1, progress)
        }
        let spread = CGSize(width: canvas.width / scale, height: min(440, canvas.height * 0.52) / scale)
        for particle in particles {
            particle.draw(beat, spread: spread)
            clearance?.fade(particle.dot)
        }
    }

    func release(_ beat: Motion.Brand, icon: CALayer) {
        layer.isHidden = beat.reduced || beat.age < Beat.hold
        guard !layer.isHidden else { return }
        _ = align(with: icon)
        let light = beat.progress(Beat.hold, 0.3)
        let dissolve = beat.progress(Beat.hold + 0.22, 0.49)
        layer.opacity = Float(light)
        for trace in strokes {
            trace.strokeEnd = 1
            trace.opacity = Float(1 - dissolve)
            trace.lineWidth = ChromeMetrics.Brand.markWidth * (1 - dissolve)
        }
        for particle in particles {
            particle.release(beat)
            clearance?.fade(particle.dot)
        }
    }

    private func align(with icon: CALayer) -> CGFloat {
        let scale = icon.bounds.width / layer.bounds.width
        layer.position = icon.position
        layer.transform = CATransform3DScale(icon.transform, scale, scale, 1)
        return scale
    }

    private static func start(_ index: Int) -> Double { 0.64 + 0.105 * Double(index) }
    private static func span(_ index: Int) -> Double { 0.98 - 0.115 * Double(index) }

    private struct Particle {
        let dot = CALayer()
        let target: CGPoint
        let side: Double
        let offset: CGPoint
        let delay: Double
        let span: Double
        let brightness: Double

        init(index: Int, target: CGPoint, arrival: Double) {
            func seed(_ k: Double) -> Double { 0.5 + 0.5 * sin(Double(index) * k + 31.6) }
            self.target = target
            side = target.x < 256 ? -1 : 1
            offset = CGPoint(x: side * (0.08 + 0.34 * seed(51.29)), y: seed(39.76) - 0.5)
            delay = max(0, arrival - 1.14) + 0.16 * seed(11.3)
            span = max(0.65, (arrival - delay) * (1.15 + 0.25 * seed(13.17)))
            brightness = 0.28 + seed(4.12) * 0.65
            let radius = 2.2 + seed(5.41) * 3.3
            dot.bounds = CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2)
            dot.cornerRadius = radius
        }

        func release(_ beat: Beat) {
            let t = beat.progress(Beat.hold + 0.24 + delay * 0.22, 0.69 + 0.12 * span)
            let dx = target.x - 256 + offset.x * 240
            let dy = target.y - 256 + offset.y * 160
            dot.position = CGPoint(x: target.x + dx * t, y: target.y + dy * t)
            dot.opacity = Float(brightness * Beat.three(t, 0.18, 0, 1, 0))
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
        let length = segments.reduce(0) { $0 + $1.length }
        let count = max(1, Int((length / 8).rounded()))
        let stride = length / Double(count)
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

    // The icon/make-icon.swift centerlines in drawing order. Keep the short bevel between
    // the two lower-right arcs: the diagonal ends on that edge, not outside its rounded join.
    nonisolated static func mark(scale: CGFloat) -> [CGPath] {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: 256 + (x - 11.81554445) * scale, y: 256 + (y - 12) * scale)
        }
        var path = CGMutablePath()
        var paths: [CGPath] = []
        func arc(_ x: CGFloat, _ y: CGFloat, radius: CGFloat, reverse: Bool = false) {
            let start = path.currentPoint
            let end = point(x, y)
            let dx = end.x - start.x
            let dy = end.y - start.y
            let r = scale * radius
            let offset = sqrt(max(0, r * r / (dx * dx + dy * dy) - 0.25)) * (reverse ? -1 : 1)
            let center = CGPoint(x: start.x + dx / 2 - dy * offset, y: start.y + dy / 2 + dx * offset)
            path.addArc(
                center: center, radius: r,
                startAngle: atan2(start.y - center.y, start.x - center.x),
                endAngle: atan2(end.y - center.y, end.x - center.x), clockwise: reverse)
        }
        path.move(to: point(6.351, 21))
        path.addLine(to: point(18.587, 21))
        arc(19.293, 20.709, radius: 1, reverse: true)
        path.addLine(to: point(20.461, 19.546))
        arc(20.628, 18.347, radius: 1, reverse: true)
        path.addLine(to: point(12.214, 3.381))
        path.move(to: point(12, 4))
        arc(13, 3, radius: 1)
        path.addLine(to: point(19.297, 3))
        arc(19.948, 4.759, radius: 1)
        path.addLine(to: point(15.252, 8.784))
        paths.append(path)

        path = CGMutablePath()
        path.move(to: point(12, 4))
        path.addLine(to: point(12, 12))
        path.addLine(to: point(5.707, 5.708))
        arc(4, 6.415, radius: 1.002, reverse: true)
        path.addLine(to: point(4, 12.172))
        arc(4.586, 13.586, radius: 2, reverse: true)
        path.addLine(to: point(12, 21))
        paths.append(path)

        path = CGMutablePath()
        path.move(to: point(8.046, 17.046))
        path.addLine(to: point(3.881, 17.019))
        arc(3.25, 18.8, radius: 1, reverse: true)
        path.addLine(to: point(5.726, 20.781))
        arc(6.351, 21, radius: 1, reverse: true)
        paths.append(path)

        path = CGMutablePath()
        path.move(to: point(12, 12))
        path.addLine(to: point(20, 20.009))
        paths.append(path)
        return paths
    }
}
