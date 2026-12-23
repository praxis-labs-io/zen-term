import AppKit

final class OnboardingProgress: NSView, ThemeReapplying {
    private static let diameter = ChromeMetrics.Spacing.s6
    private static let pitch = ChromeMetrics.Spacing.s16
    private let count = OnboardingNavigation.Screen.allCases.count - 1
    private let marker = CALayer()
    private var index: Int?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        marker.bounds.size = NSSize(width: Self.diameter, height: Self.diameter)
        marker.cornerRadius = ChromeMetrics.Radius.capsule(Self.diameter)
        layer?.addSublayer(marker)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        reapplyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var intrinsicContentSize: NSSize {
        NSSize(width: CGFloat(count) * Self.pitch, height: Self.pitch)
    }

    func select(_ step: Int) {
        setAccessibilityLabel("Step \(step) of \(count)")
        let position = NSPoint(x: (CGFloat(step) - 0.5) * Self.pitch, y: Self.pitch / 2)
        if index == nil {
            marker.position = position
        } else {
            Motion.ease(marker, keyPath: "position", to: NSValue(point: position), duration: Motion.Showcase.progress)
        }
        index = step
    }

    func reapplyTheme() {
        marker.backgroundColor = Theme.current.chrome.ink(.normal).cgColor
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        Theme.current.chrome.fill(.active).setFill()
        let offset = (Self.pitch - Self.diameter) / 2
        for dot in 0..<count {
            let rect = NSRect(
                x: CGFloat(dot) * Self.pitch + offset, y: offset,
                width: Self.diameter, height: Self.diameter)
            NSBezierPath(ovalIn: rect).fill()
        }
    }
}
