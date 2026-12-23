import AppKit

final class OnboardingFooter: NSView {
    private typealias Space = ChromeMetrics.Spacing
    private let skip = AppButton(title: "Skip Setup", variant: .quietLink)
    private let back = AppButton(title: "Back", variant: .link)
    private let progress = OnboardingProgress()
    let primary: ShowcaseAction

    var focusStops: [NSView] { [skip, back, primary].filter { !$0.isHidden } }

    init(send: @escaping (OnboardingNavigation.Action) -> Void) {
        primary = ShowcaseAction("Continue") { send(.advance) }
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

    func update(_ screen: OnboardingNavigation.Screen) {
        skip.isHidden = !screen.canSkip
        back.isHidden = !screen.canGoBack
        primary.title = screen == .connect ? "Start Using ZenTerm" : "Continue"
        primary.setAccessibilityLabel(primary.title)
        progress.select(screen.rawValue)
        needsLayout = true
    }

    private var compact: Bool { bounds.width < ChromeMetrics.Modal.wide }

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
