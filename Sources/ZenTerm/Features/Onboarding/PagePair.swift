import AppKit

// Lay out the page beyond the clip at its final size. Only the conversation's edge moves.
final class PagePair: NSView {
    enum Layout { case page, card }
    private let layoutMode: Layout
    private var conversationShare: CGFloat { layoutMode == .card ? 0.58 : 0.43 }
    private let conversation: NSView
    private let result: NSView
    private var placement: [NSLayoutConstraint] = []
    private var stacked = false
    var onLand: (() -> Void)?
    private var opened = false
    private var seam: NSLayoutConstraint?
    private var landing: NSLayoutConstraint?

    init(_ conversation: NSView, _ result: NSView, layout: Layout = .page) {
        layoutMode = layout
        self.conversation = conversation
        self.result = result
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = true
        result.setAccessibilityHidden(true)
        for pane in [conversation, result] {
            pane.translatesAutoresizingMaskIntoConstraints = false
            addSubview(pane)
        }
        NSLayoutConstraint.activate([
            conversation.leadingAnchor.constraint(equalTo: leadingAnchor),
            conversation.topAnchor.constraint(equalTo: topAnchor),
        ])
        place()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private var stacks: Bool {
        layoutMode == .page && bounds.width > 0 && bounds.width < ChromeMetrics.Sample.reflowWidth
    }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { settle() }
        super.setFrameSize(newSize)
        if stacks != stacked { needsUpdateConstraints = true }
    }

    override func updateConstraints() {
        if stacks != stacked { place() }
        super.updateConstraints()
    }

    func open(animated: Bool) {
        guard !opened else { return }
        opened = true
        result.setAccessibilityHidden(false)
        guard animated, !bounds.isEmpty, !Motion.isReduceMotionEnabled(), let seam else {
            place()
            onLand?()
            return
        }
        landing = finalEdge
        let distance = stacked ? bounds.height - Self.topHeight : bounds.width * (1 - conversationShare)
        Motion.drawerSlide(
            panel: result, opening: true, parkOffset: .zero, animate: [(seam, -distance)], in: self,
            beforeSlide: {}, completion: { [weak self] in self?.settle() })
    }

    func settle() {
        guard let landing else { return }
        seam?.isActive = false
        seam = landing
        landing.isActive = true
        self.landing = nil
        onLand?()
    }

    private static var topHeight: CGFloat { ChromeMetrics.Spacing.s32 + ChromeMetrics.windowGutter }

    private var finalEdge: NSLayoutConstraint {
        stacked
            ? result.topAnchor.constraint(equalTo: topAnchor, constant: Self.topHeight)
            : conversation.widthAnchor.constraint(equalTo: widthAnchor, multiplier: conversationShare)
    }

    private func place() {
        settle()
        seam?.isActive = false
        NSLayoutConstraint.deactivate(placement)
        stacked = stacks
        let gap = ChromeMetrics.panelGap
        let height = ChromeMetrics.Sample.minHeight / 2
        placement =
            stacked
            ? [
                conversation.trailingAnchor.constraint(equalTo: trailingAnchor),
                result.leadingAnchor.constraint(equalTo: leadingAnchor),
                result.trailingAnchor.constraint(equalTo: trailingAnchor),
                conversation.bottomAnchor.constraint(equalTo: bottomAnchor),
                result.heightAnchor.constraint(equalTo: heightAnchor, constant: -Self.topHeight),
                heightAnchor.constraint(greaterThanOrEqualToConstant: Self.topHeight + height + gap),
            ]
            : [
                conversation.bottomAnchor.constraint(equalTo: bottomAnchor),
                result.topAnchor.constraint(equalTo: topAnchor),
                result.bottomAnchor.constraint(equalTo: bottomAnchor),
                result.leadingAnchor.constraint(equalTo: conversation.trailingAnchor, constant: gap),
                result.widthAnchor.constraint(
                    equalTo: widthAnchor, multiplier: 1 - conversationShare, constant: -gap),
                heightAnchor.constraint(greaterThanOrEqualToConstant: height),
            ]
        seam =
            opened
            ? finalEdge
            : (stacked
                ? result.topAnchor.constraint(equalTo: bottomAnchor)
                : conversation.trailingAnchor.constraint(equalTo: trailingAnchor))
        NSLayoutConstraint.activate(placement)
        seam?.isActive = true
    }
}
