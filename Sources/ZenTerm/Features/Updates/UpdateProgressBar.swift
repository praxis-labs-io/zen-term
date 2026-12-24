import AppKit

/// Not `NSProgressIndicator`, which tints from `effectiveAppearance` rather than the theme.
final class UpdateProgressBar: NSView, ThemeReapplying {
    private let fill = CALayer()
    private static let thickness: CGFloat = 4
    private static let sweepFraction: CGFloat = 0.3

    var fraction: Double? {
        didSet {
            guard fraction != oldValue else { return }
            setAccessibilityValue(fraction)
            apply()
        }
    }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = ChromeMetrics.Radius.capsule(Self.thickness)
        layer?.masksToBounds = true
        fill.cornerRadius = ChromeMetrics.Radius.capsule(Self.thickness)
        layer?.addSublayer(fill)
        setAccessibilityElement(true)
        setAccessibilityRole(.progressIndicator)
        setAccessibilityMinValue(0)
        setAccessibilityMaxValue(1)
        reapplyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: Self.thickness) }

    override func layout() {
        super.layout()
        apply()
    }

    func reapplyTheme() {
        let chrome = Theme.current.chrome
        layer?.backgroundColor = chrome.fill(.rest).cgColor
        fill.backgroundColor = chrome.accent.nsColor.cgColor
    }

    private func apply() {
        guard bounds.width > 0 else { return }
        if let fraction {
            Motion.cancel(fill, keyPath: "position.x")
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            fill.frame = CGRect(
                x: 0, y: 0, width: bounds.width * CGFloat(min(max(fraction, 0), 1)), height: bounds.height)
            CATransaction.commit()
        } else {
            startSweep()
        }
    }

    private func startSweep() {
        let segment = bounds.width * Self.sweepFraction
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fill.frame = CGRect(x: 0, y: 0, width: segment, height: bounds.height)
        CATransaction.commit()
        Motion.loop(fill, keyPath: "position.x", from: segment / 2, to: bounds.width - segment / 2)
    }
}
