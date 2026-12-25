import AppKit

final class BrandRibbons {
    private typealias Beat = Motion.Brand
    let layer = CAReplicatorLayer()
    private let waves = CALayer()
    private let ink = CAGradientLayer()
    private let strands = (0..<26).map { _ in CAShapeLayer() }
    private let dust = (0..<36).map { _ in CALayer() }
    private let lights = [5, 14, 21].map { ($0, CAShapeLayer()) }
    private let spark = CAShapeLayer()

    init() {
        layer.instanceCount = 2
        layer.instanceTransform = CATransform3DMakeScale(-1, -1, 1)
        layer.addSublayer(waves)
        waves.frame = CGRect(x: -600, y: -202, width: 600, height: 404)
        waves.addSublayer(ink)
        ink.frame = waves.bounds
        ink.startPoint = CGPoint(x: 0, y: 0.5)
        ink.endPoint = CGPoint(x: 1, y: 0.5)
        let mask = CALayer()
        mask.frame = ink.bounds
        ink.mask = mask
        for (index, strand) in strands.enumerated() {
            strand.fillColor = nil
            strand.strokeColor = Theme.current.chrome.accent.nsColor.cgColor
            strand.lineWidth = index.isMultiple(of: 8) ? 1.25 : 0.72
            strand.opacity = Float(0.18 + 0.36 * sin(Double(index) / 25 * .pi))
            mask.addSublayer(strand)
        }
        for dot in dust { waves.addSublayer(dot) }
        for (index, pair) in lights.enumerated() {
            let light = pair.1
            light.fillColor = nil
            light.lineWidth = index == 1 ? 1.8 : 1.2
            light.lineCap = .round
            light.lineDashPattern = [[22, 860], [48, 860], [11, 860]][index]
            waves.addSublayer(light)
        }
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: 214))
        path.addCurve(to: CGPoint(x: 346, y: 181), control1: CGPoint(x: 105, y: 145), control2: CGPoint(x: 205, y: 310))
        path.addCurve(to: CGPoint(x: 600, y: 202), control1: CGPoint(x: 487, y: 52), control2: CGPoint(x: 505, y: 208))
        spark.path = path
        spark.fillColor = nil
        spark.lineWidth = ChromeMetrics.Brand.sparkWidth
        spark.lineDashPattern = [90, 640]
        spark.lineCap = .round
        spark.frame = waves.frame
        layer.addSublayer(spark)
    }

    func tint(_ chrome: ChromeTheme) {
        let accent = chrome.accent.nsColor.cgColor
        let contrast = ShowcaseGradient(chrome).contrast
        ink.colors = [0.08, 0.72, 1].map { chrome.tint(chrome.accent, alpha: $0 * contrast).cgColor }
        for dot in dust { dot.backgroundColor = accent }
        for (_, light) in lights { light.strokeColor = accent }
        spark.strokeColor = accent
    }

    func draw(_ beat: Motion.Brand, tilt: Double) {
        waves.opacity = beat.waves
        let drift = Drift(beat: beat, tilt: tilt)
        for (index, strand) in strands.enumerated() {
            let q = Double(index) / 25
            strand.path = drift.path(q)
            if beat.age < 2.4 && !beat.reduced {
                let length = 800 * beat.travel(index, fraction: q)
                strand.lineDashPattern = [NSNumber(value: length), 1200]
            } else if strand.lineDashPattern != nil {
                strand.lineDashPattern = nil
            }
        }
        for (index, pair) in lights.enumerated() {
            let (source, light) = pair
            let phase = (1 + drift.time / (4.6 + Double(index) * 0.72) + Double(index) * 0.31)
                .truncatingRemainder(dividingBy: 1)
            light.path = strands[source].path
            light.lineDashPhase = 58 - phase * 770
            let shine = drift.strength * 0.75 * pow(sin(.pi * phase), 2)
            light.opacity = Float(beat.progress(2, 1, curve: .linear) * shine)
        }
        for (index, dot) in dust.enumerated() {
            dot.isHidden = beat.reduced
            if !beat.reduced { drift.place(dot, index: index, beat: beat) }
        }
        let phase = beat.progress(0.23, 1.66, curve: .spark)
        spark.opacity = Float(Beat.three(phase, 0.52, 0, 0.85, 0))
        spark.lineDashPhase = Beat.three(phase, 0.52, 100, -200, -630)
    }

    private struct Drift {
        let time: Double
        let mix: Double
        let strength: Double
        let tilt: Double
        let sweep: Double
        let lift: Double
        let fold: Double

        init(beat: Beat, tilt: Double) {
            time = (beat.age - 2.6) * 0.43
            mix = beat.reduced ? 0 : min(1, beat.age * 0.43 / 2.3)
            strength = 0.31 * mix * mix * (3 - 2 * mix)
            self.tilt = tilt
            sweep = sin(0.86 * time)
            lift = sin(1.27 * time + 0.8)
            fold = sin(0.57 * time + 1.6)
        }

        func path(_ q: Double) -> CGPath {
            let k = q - 0.5
            let flutter = strength * sin(1.63 * time + 5.1 * q + 0.4 * sin(time * 0.71))
            let y = 150 + q * 144 + strength * (64 * sweep + 78 * k * fold)
            let crest = -40 + q * 370 + strength * (118 * lift - 220 * k * (1 + fold) + 64 * tilt) + 32 * flutter
            let trough = 425 - q * 230 + strength * (96 * sin(0.94 * time + 2) + 185 * k * (1 + sweep))
            let bend = 210 - 58 * q + strength * (42 * sin(time + q * 2.2) + 36 * k * lift + 42 * tilt) - 17 * flutter
            let pivot = 346 + strength * (58 * fold + 18 * sin(time + q))
            let path = CGMutablePath()
            path.move(to: CGPoint(x: -16, y: y))
            path.addCurve(
                to: CGPoint(x: pivot, y: bend), control1: CGPoint(x: 105, y: crest),
                control2: CGPoint(x: 205, y: trough))
            path.addCurve(
                to: CGPoint(x: 600, y: 202), control1: CGPoint(x: 2 * pivot - 205, y: 2 * bend - trough),
                control2: CGPoint(x: 505, y: 202 + q * 12 + strength * 38 * sin(0.77 * time + q * 3)))
            return path
        }

        func place(_ dot: CALayer, index: Int, beat: Beat) {
            let i = Double(index)
            let x = Double(50 + index * 127 % 500)
            let y = 202 + sin(41 * i) * Double(index * 87 % 150)
            let flicker = 0.5 + 0.5 * sin(time * (1.3 + Double(index % 5) * 0.4) + i * 5)
            let radius = 0.6 + Double(index % 3) * 0.35 + mix * 0.42 * pow(flicker, 12)
            let glow = Beat.mix(0.18 + 0.08 * Double(index % 6), 0.11 + 0.13 * flicker + 0.48 * pow(flicker, 14), mix)
            dot.opacity = Float(beat.progress(0.12 + x / 430, 0.5, curve: .linear) * glow)
            dot.position = CGPoint(
                x: x + strength * 7 * sin(time * 0.53 + i),
                y: y + strength * (7 * sin(time * 0.8 + i * 2) + 12 * tilt))
            dot.bounds = CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2)
            dot.cornerRadius = radius
        }
    }
}
