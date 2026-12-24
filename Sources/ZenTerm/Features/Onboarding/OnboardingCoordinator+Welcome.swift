import AppKit

extension OnboardingCoordinator {
    func handoff(in window: ShowcaseWindow, lifetime: ShowcaseLifetime) {
        guard !Motion.isReduceMotionEnabled(), let root = window.contentView else { return }
        let glow = WelcomeGlow(frame: root.bounds)
        glow.autoresizingMask = [.width, .height]
        root.addSubview(glow, positioned: .below, relativeTo: nil)
        lifetime.onCancel { [weak glow] in
            glow?.layer?.removeAllAnimations()
            glow?.removeFromSuperview()
        }
        lifetime.onCancel(
            lifetime.clock.schedule(after: Motion.Brand.glowHold) { [weak glow] in
                guard let glow else { return }
                Motion.fade(glow, to: 0, duration: Motion.Brand.afterglow) { [weak glow] in
                    glow?.removeFromSuperview()
                }
            })
    }

    private final class WelcomeGlow: NSView, ThemeReapplying {
        private let halo = BrandHalo.make()
        override var isFlipped: Bool { true }

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.addSublayer(halo)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            halo.bounds = CGRect(x: 0, y: 0, width: bounds.width * 1.12, height: bounds.height * 0.92)
            halo.position = CGPoint(x: bounds.midX, y: bounds.height * 0.37)
            CATransaction.commit()
        }

        func reapplyTheme() {
            if Motion.isReduceMotionEnabled() { removeFromSuperview() } else { BrandHalo.tint(halo) }
        }
    }
}
