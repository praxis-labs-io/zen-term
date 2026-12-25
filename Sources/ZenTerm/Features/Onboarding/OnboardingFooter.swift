import AppKit

final class OnboardingFooter: NSView {
    private typealias Space = ChromeMetrics.Spacing
    private let skip = AppButton(title: "Skip Setup", variant: .quietLink)
    let back = AppButton(title: "Back", variant: .link)
    private let progress = OnboardingProgress()
    let primary: ShowcaseAction
    private let widestPrimary: CGFloat

    var focusStops: [NSView] { [skip, back, primary] }

    init(send: @escaping (OnboardingNavigation.Action) -> Void) {
        primary = ShowcaseAction(AgentOptIn.FinalAction.connectTitle, size: .footer, softensLightGradient: true) {
            send(.advance)
        }
        widestPrimary = primary.intrinsicContentSize.width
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

    func update(_ screen: OnboardingNavigation.Screen, final: AgentOptIn.FinalAction? = nil) {
        skip.isHidden = !(final?.offersExit ?? screen.canSkip)
        skip.setTitle(final == nil ? "Skip Setup" : AgentOptIn.FinalAction.exitTitle)
        back.isHidden = !screen.canGoBack
        back.isEnabled = final?.isEnabled ?? true
        primary.isEnabled = back.isEnabled
        primary.title = final?.title ?? "Continue"
        progress.select(screen.rawValue)
        needsLayout = true
    }

    // Fits the longest title whatever the current one is, so a new title never changes the footer's height.
    private var compact: Bool {
        let actions = Space.s24 + widestPrimary + Space.s12 + back.intrinsicContentSize.width
        return bounds.width / 2 < actions + Space.s12 + progress.intrinsicContentSize.width / 2
    }

    override func setFrameSize(_ newSize: NSSize) {
        let wasCompact = compact
        super.setFrameSize(newSize)
        if compact != wasCompact { invalidateIntrinsicContentSize() }
    }

    override var intrinsicContentSize: NSSize {
        let extra = compact ? progress.intrinsicContentSize.height + Space.s8 : 0
        return NSSize(
            width: NSView.noIntrinsicMetric, height: primary.intrinsicContentSize.height + Space.s16 * 2 + extra)
    }

    override func layout() {
        super.layout()
        let center = Space.s16 + primary.intrinsicContentSize.height / 2
        func place(_ view: NSView, at x: CGFloat, centerY: CGFloat) {
            let size = view.intrinsicContentSize
            view.frame = NSRect(x: x, y: centerY - size.height / 2, width: size.width, height: size.height)
        }
        place(skip, at: Space.s20, centerY: center)
        place(primary, at: bounds.maxX - Space.s24 - primary.intrinsicContentSize.width, centerY: center)
        place(back, at: primary.frame.minX - Space.s12 - back.intrinsicContentSize.width, centerY: center)
        let dots = progress.intrinsicContentSize
        let row = compact ? primary.frame.maxY + Space.s8 + dots.height / 2 : center
        place(progress, at: bounds.midX - dots.width / 2, centerY: row)
    }
}
