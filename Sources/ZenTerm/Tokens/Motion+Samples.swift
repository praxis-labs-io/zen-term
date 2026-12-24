import AppKit
import TerminalKit

extension Motion {
    // An onboarding example's entrance, and the pace of the moves it makes on its own.
    enum Sample {
        static let interval: TimeInterval = 3.3
        static let firstMove: TimeInterval = 2.24
        static let returnMove: TimeInterval = 2.1
        // Between a sample terminal's last change and the tour's next move.
        static let readingBeat: TimeInterval = 1.3
        static let pagesReadingBeat: TimeInterval = 3.5
        static let pagesInterval: TimeInterval = 5.5
        static let keystroke: TimeInterval = 0.03
        static let commandBurst = keystroke * 0.65
        static let commandWordGap = keystroke * 2
        static let commandLaunch: TimeInterval = 0.6
        static let commandResult: TimeInterval = 0.82
        // From an example's first draw until its pieces have landed.
        static let arrival: TimeInterval = 1.1
        private static let blinkPeriod: TimeInterval = 1.2
        private static let unfocusedBlinkLow = 0.35

        static let cue: TimeInterval = 0.38
        static let pressDuration: TimeInterval = 0.11

        @discardableResult
        static func signal(_ view: NSView) -> CALayer? {
            guard !Motion.isReduceMotionEnabled(), let host = view.window?.contentView,
                let layer = host.layer, !view.visibleRect.isEmpty
            else { return nil }
            let side = ChromeMetrics.Height.xl
            let ring = CALayer()
            ring.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            let rect = host.convert(view.visibleRect, from: view)
            ring.position = CGPoint(x: rect.midX, y: rect.midY)
            ring.cornerRadius = ChromeMetrics.Radius.capsule(side)
            ring.borderColor = Theme.current.chrome.accent.nsColor.cgColor
            ring.borderWidth = ChromeMetrics.Border.paneFocus
            ring.opacity = 0
            // AppKit can reorder a window's view-backed sublayers when a float mounts.
            ring.zPosition = 1
            layer.addSublayer(ring)
            let grow = CABasicAnimation(keyPath: "transform.scale")
            grow.fromValue = 0.22
            grow.toValue = 1
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0, 1, 0.8, 0]
            fade.keyTimes = [0, 0.12, 0.6, 1]
            let pulse = CAAnimationGroup()
            pulse.animations = [grow, fade]
            pulse.duration = cue + pressDuration
            grow.timingFunction = Motion.easeOutTiming
            CATransaction.begin()
            CATransaction.setCompletionBlock(Motion.landing { [weak ring] in ring?.removeFromSuperlayer() })
            ring.add(pulse, forKey: "sample.signal")
            CATransaction.commit()
            return ring
        }

        enum Piece {
            case sidebar
            case frame
            case pane(Int)
            case tabs
            case tab(Int)

            fileprivate var offset: NSSize {
                switch self {
                case .sidebar: NSSize(width: -125, height: 0)
                case .frame: .zero
                case .pane(let index): NSSize(width: 72, height: index == 0 ? 100 : -100)
                case .tabs: NSSize(width: 48, height: -22)
                case .tab: NSSize(width: 48, height: 0)
                }
            }

            fileprivate var delay: CFTimeInterval {
                switch self {
                case .frame, .sidebar: 0
                case .pane(let index): 0.145 * Double(index + 1)
                case .tabs: 0.61
                case .tab(let index): 0.61 + 0.08 * Double(index + 1)
                }
            }

            fileprivate var duration: CFTimeInterval {
                switch self {
                case .sidebar: 0.73
                case .frame: 0.3
                case .pane: 0.77
                case .tabs, .tab: 0.48
                }
            }
        }

        static func arrive(_ view: NSView, as piece: Piece) {
            guard !Motion.isReduceMotionEnabled() else { return }
            view.wantsLayer = true
            guard let layer = view.layer else { return }
            let slide = CABasicAnimation(keyPath: "transform.translation")
            slide.fromValue = NSValue(size: piece.offset)
            slide.toValue = NSValue(size: .zero)
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            let arrival = CAAnimationGroup()
            arrival.animations = [slide, fade]
            arrival.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + piece.delay
            arrival.duration = piece.duration
            arrival.timingFunction = Motion.landingTiming
            arrival.fillMode = .backwards
            layer.add(arrival, forKey: "sample.arrival")
        }

        // Without the keyboard a cursor only dims, and does so while the focused one is lit.
        static func blink(_ view: NSView, isFocused: Bool) {
            guard let layer = view.layer, layer.animation(forKey: "sample.blink") == nil else { return }
            let blink = CAKeyframeAnimation(keyPath: "opacity")
            blink.values = isFocused ? [1, 0] : [unfocusedBlinkLow, 1]
            blink.keyTimes = [0, 0.5, 1]
            blink.calculationMode = .discrete
            blink.duration = blinkPeriod
            blink.repeatCount = .infinity
            layer.add(blink, forKey: "sample.blink")
        }

        static func stopBlinking(_ view: NSView) { view.layer?.removeAnimation(forKey: "sample.blink") }

        static func settle(_ view: NSView) { view.layer?.removeAnimation(forKey: "sample.arrival") }
    }
}
