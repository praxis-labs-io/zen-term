import AppKit

final class OnboardingFooter: NSView {
    private typealias Size = ChromeMetrics.StepCards
    private let skip = AppButton(title: "Skip Setup", variant: .link)
    let back = AppButton(title: "Back", variant: .link)
    private let progress = OnboardingProgress()
    let primary: ShowcaseAction

    var focusStops: [NSView] { [skip, back, primary] }

    init(send: @escaping (OnboardingNavigation.Action) -> Void) {
        primary = ShowcaseAction("Continue", size: .footer, softensLightGradient: true) { send(.advance) }
        super.init(frame: .zero)
        skip.onTap = { send(.skip) }
        back.onTap = { send(.back) }
        skip.isKeyboardFocusable = true
        back.isKeyboardFocusable = true
        for view in [skip, progress, back, primary] {
            view.translatesAutoresizingMaskIntoConstraints = true
            addSubview(view)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func update(_ screen: OnboardingNavigation.Screen, _ advance: AgentOptIn.Advance = .proceed) {
        let isReady = advance != .connecting
        skip.isHidden = !screen.canSkip
        skip.setTitle(advance == .retry ? "Continue" : "Skip Setup")
        back.isHidden = !screen.canGoBack
        for button in [skip, back, primary] { button.isEnabled = isReady }
        primary.title = screen.next == nil ? "Start Using ZenTerm" : Self.title(advance)
        progress.select(screen.place)
        needsLayout = true
    }

    func waitForWorkspaces() {
        for button in [skip, back, primary] { button.isEnabled = false }
        primary.title = "Opening Workspaces…"
        needsLayout = true
    }

    private static func title(_ advance: AgentOptIn.Advance) -> String {
        switch advance {
        case .proceed: "Continue"
        case .connecting: "Connecting…"
        case .retry: "Try Again"
        }
    }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: Size.footer) }

    override func layout() {
        super.layout()
        func place(_ view: NSView, at x: CGFloat) {
            let size = view.intrinsicContentSize
            view.frame = NSRect(x: x, y: (bounds.height - size.height) / 2, width: size.width, height: size.height)
        }
        place(skip, at: Size.footerInset + ChromeMetrics.Spacing.s6)
        place(primary, at: bounds.maxX - Size.footerInset - primary.intrinsicContentSize.width)
        place(back, at: primary.frame.minX - ChromeMetrics.Spacing.s16 - back.intrinsicContentSize.width)
        place(progress, at: bounds.midX - progress.intrinsicContentSize.width / 2)
    }
}
