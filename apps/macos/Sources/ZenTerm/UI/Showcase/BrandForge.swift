import AppKit
import ZenTermCore

final class BrandForge {
    private typealias Beat = Motion.Brand
    private var strokes: [CAShapeLayer] = []
    let layer = CALayer()

    init() {
        layer.bounds = CGRect(x: 0, y: 0, width: 512, height: 512)
        for path in Self.mark(scale: ChromeMetrics.Brand.markScale) {
            let trace = CAShapeLayer()
            trace.frame = layer.bounds
            trace.path = path
            trace.fillColor = nil
            trace.lineWidth = ChromeMetrics.Brand.markWidth
            trace.lineCap = .round
            trace.lineJoin = .round
            // swiftlint:disable:next hand_built_shadow - The mark emits light, not a chrome elevation shadow.
            trace.shadowOpacity = 1
            trace.shadowOffset = .zero
            trace.shadowRadius = ChromeMetrics.Brand.traceGlow
            layer.addSublayer(trace)
            strokes.append(trace)
        }
    }

    func tint(_ chrome: ChromeTheme) {
        let accent = chrome.accent.nsColor.cgColor
        for trace in strokes {
            trace.strokeColor = accent
            trace.shadowColor = accent
        }
    }

    func draw(_ beat: Motion.Brand, icon: CALayer) {
        let fade = beat.progress(Beat.Enter.icon + 0.25, 0.35)
        layer.isHidden = beat.reduced || beat.age < Beat.Enter.mark || fade == 1
        guard !layer.isHidden else { return }
        align(with: icon)
        layer.opacity = Float(1 - fade)
        for (index, trace) in strokes.enumerated() {
            let step = 0.07 * Double(index)
            let drawn = beat.progress(Beat.Enter.mark + step, 0.62 - step)
            trace.strokeEnd = drawn
            trace.isHidden = drawn == 0
        }
    }

    private func align(with icon: CALayer) {
        let scale = icon.bounds.width / layer.bounds.width
        layer.position = icon.position
        layer.transform = CATransform3DScale(icon.transform, scale, scale, 1)
    }

    // The apps/macos/icon/make-icon.swift centerlines in drawing order. Keep the short bevel between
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
