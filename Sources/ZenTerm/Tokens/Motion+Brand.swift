import AppKit

extension Motion {
    struct Brand {
        static let entranceFPS: Float = 60
        static let idleFPS: Float = 24
        static let hold: TimeInterval = 1.15
        static let resolution: TimeInterval = hold + 0.95
        static let departure: TimeInterval = 0.38
        static let idle: TimeInterval = 3.8
        static let afterglow: TimeInterval = 1.5
        static let glowHold: TimeInterval = 0.4

        let age: TimeInterval
        let reduced: Bool

        func progress(_ start: Double, _ span: Double, curve: Curve = .smooth) -> Double {
            reduced ? 1 : curve.value((age - start) / span)
        }

        var halo: Float {
            if reduced { return 1 }
            if age < Self.idle { return Float(Self.three(progress(0, Self.idle), 0.4, 0, 1, 0.7)) }
            let cycle = (age - Self.idle).truncatingRemainder(dividingBy: 11.2)
            return Float(1 - 0.3 * Curve.smooth.value(abs(cycle - 5.6) / 5.6))
        }

        var waves: Float {
            let phase = progress(0, 5.7)
            if phase < 0.04 { return Float(0.86 * phase / 0.04) }
            return Float(Self.three((phase - 0.04) / 0.96, 0.34 / 0.96, 0.86, 0.92, 0.65))
        }

        func travel(_ index: Int, fraction: Double) -> Double {
            let delay = 0.2 + 0.22 * fraction
            let span = 1.5 + 0.48 * fraction + 0.07 * sin(Double(index) * 2.4)
            let phase = progress(delay, span, curve: .linear)
            return phase * (1.42 - 0.42 * phase)
        }

        static func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }

        static func three(_ t: Double, _ stop: Double, _ a: Double, _ b: Double, _ c: Double) -> Double {
            t < stop ? mix(a, b, t / stop) : mix(b, c, (t - stop) / (1 - stop))
        }

        enum Curve {
            case linear, smooth, gather, trace, resolve, settle, glimmer, rise, spark

            private var points: (Double, Double, Double, Double) {
                switch self {
                case .linear: (0, 0, 1, 1)
                case .smooth: (0.42, 0, 0.58, 1)
                case .gather: (0.28, 0.04, 0.3, 1)
                case .trace: (0.37, 0, 0.22, 1)
                case .resolve: (0.22, 0.62, 0.25, 1)
                case .settle: (0.25, 0.05, 0.22, 1)
                case .glimmer: (0.42, 0, 0.26, 1)
                case .rise: (0.2, 0.74, 0.18, 1)
                case .spark: (0.42, 0, 1, 1)
                }
            }

            func value(_ x: Double) -> Double {
                guard x > 0, x < 1, self != .linear else { return min(1, max(0, x)) }
                func cubic(_ t: Double, _ p: Double, _ q: Double) -> Double {
                    let u = 1 - t
                    return 3 * u * u * t * p + 3 * u * t * t * q + t * t * t
                }
                let (a, b, c, d) = points
                var low = 0.0
                var high = 1.0
                for _ in 0..<14 {
                    let mid = (low + high) / 2
                    if cubic(mid, a, c) < x { low = mid } else { high = mid }
                }
                return cubic((low + high) / 2, b, d)
            }
        }
    }
}
