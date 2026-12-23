import AppKit

extension Motion {
    // An onboarding example's entrance, and the pace of the moves it makes on its own.
    enum Sample {
        static let interval: TimeInterval = 4.2
        static let firstMove: TimeInterval = 2.24
        static let returnMove: TimeInterval = 2.1

        enum Piece {
            case sidebar
            case pane(Int)
            case tabs
            case tab(Int)

            fileprivate var offset: NSSize {
                switch self {
                case .sidebar: NSSize(width: -125, height: 0)
                case .pane(let index): NSSize(width: 72, height: index == 0 ? 100 : -100)
                case .tabs: NSSize(width: 48, height: -22)
                case .tab: NSSize(width: 48, height: 0)
                }
            }

            fileprivate var delay: CFTimeInterval {
                switch self {
                case .sidebar: 0
                case .pane(let index): 0.145 * Double(index + 1)
                case .tabs: 0.61
                case .tab(let index): 0.61 + 0.08 * Double(index + 1)
                }
            }

            fileprivate var duration: CFTimeInterval {
                switch self {
                case .sidebar: 0.73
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

        static func settle(_ view: NSView) { view.layer?.removeAnimation(forKey: "sample.arrival") }
    }
}
