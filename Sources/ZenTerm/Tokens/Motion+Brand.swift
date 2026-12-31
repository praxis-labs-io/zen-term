import AppKit

extension Motion {
    struct Brand {
        static let entranceFPS: Float = 60
        static let idleFPS: Float = 24
        static let hold: TimeInterval = 1.15
        static let resolution: TimeInterval = hold + 0.95

        // The welcome screen's beats, in seconds from its first frame.
        enum Enter {
            static let open = 0.1
            static let openSpan = 1.35
            static let climb = 0.2
            static let climbSpan = 1.15
            static let mark = 0.72
            static let icon = 1.28
            static let title = 1.5
            static let detail = 1.59
            static let action = 1.7
            static let wordSpan = 0.5
            static let end = action + wordSpan
        }

        // The beats of leaving it, in seconds from Get Started.
        enum Leave {
            static let words = 0.16
            static let furl = 0.5
            static let halo = 0.6
            static let cards = [0.02, 0.08]
            static let heading = 0.26
            static let contents = 0.4
            static let fade = 0.24
            static let end = 0.9
        }

        let age: TimeInterval
        let reduced: Bool

        func progress(_ start: Double, _ span: Double, curve: Curve = .smooth) -> Double {
            reduced ? 1 : curve.value((age - start) / span)
        }

        // A spring that runs a little past its place, then rests in it.
        func sprung(_ start: Double, over span: Double, damping: Double, thrown: Double) -> Double {
            guard !reduced else { return 1 }
            guard age > start else { return 0 }
            let time = (age - start) * 5 / span
            let rings = (1 - damping * damping).squareRoot()
            let swing = cos(rings * time) + (damping - thrown) / rings * sin(rings * time)
            return 1 - exp(-damping * time) * swing
        }

        static func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }

        static func three(_ t: Double, _ stop: Double, _ a: Double, _ b: Double, _ c: Double) -> Double {
            t < stop ? mix(a, b, t / stop) : mix(b, c, (t - stop) / (1 - stop))
        }

        enum Curve {
            case smooth, unfold

            private var points: (Double, Double, Double, Double) {
                switch self {
                case .smooth: (0.42, 0, 0.58, 1)
                case .unfold: (0.25, 1, 0.5, 1)
                }
            }

            func value(_ x: Double) -> Double {
                guard x > 0, x < 1 else { return min(1, max(0, x)) }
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
