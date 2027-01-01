import AppKit
import ZenTermCore

enum SettingsDetail {
    static let scrollInsets = NSEdgeInsets(
        top: ChromeMetrics.Spacing.s4,
        left: ChromeMetrics.Spacing.modalInsets.left,
        bottom: ChromeMetrics.Spacing.modalInsets.bottom,
        right: ChromeMetrics.Spacing.modalInsets.right)
    // A list's rows reach this far past the content edge, so their fill bleeds into the gutter while their text aligns.
    static let listOutset = ChromeMetrics.Spacing.controlInset

    static func pinToListContent(_ view: NSView, in stack: NSStackView) {
        view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -(listOutset + listOutset)).isActive = true
    }

    static func scroll(
        for rowsStack: NSStackView, top: CGFloat = scrollInsets.top, outset: CGFloat = 0
    ) -> NSScrollView {
        let doc = FlippedView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(rowsStack)

        let scroll = FadingScrollView(document: doc)

        NSLayoutConstraint.activate([
            doc.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            doc.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            rowsStack.topAnchor.constraint(equalTo: doc.topAnchor, constant: top),
            rowsStack.leadingAnchor.constraint(
                equalTo: doc.leadingAnchor, constant: scrollInsets.left - outset),
            rowsStack.trailingAnchor.constraint(
                equalTo: doc.trailingAnchor, constant: -scrollInsets.right + outset),
            rowsStack.bottomAnchor.constraint(
                equalTo: doc.bottomAnchor, constant: -scrollInsets.bottom),
        ])
        return scroll
    }

    // A row's text truncates before it widens Settings past its pane or window.
    static func rowLabel(_ text: String, role: ChromeType.Role, ink: InkLevel) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = ChromeType.font(role)
        label.textColor = Theme.current.chrome.ink(ink)
        label.lineBreakMode = .byTruncatingTail
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }

    static let captionGap = ChromeMetrics.Spacing.s10
    static let rowGap = ChromeMetrics.Spacing.s4
    static let groupGap = ChromeMetrics.Spacing.s20

    static func openHint() -> NSView { OpenHint() }

    static func emptyHint(_ text: String) -> NSTextField {
        let hint = NSTextField(labelWithString: text)
        hint.font = ChromeType.font(.caption, weight: .medium)
        hint.textColor = Theme.current.chrome.ink(.muted)
        return hint
    }

    static func reorderHint() -> NSTextField {
        // swiftlint:disable:next shortcut_in_copy - Settings matches these keys itself, and no keymap entry rebinds them
        let hint = NSTextField(labelWithString: "⌥↑ ⌥↓ to reorder")
        hint.font = ChromeType.font(.caption, weight: .medium)
        hint.textColor = Theme.current.chrome.ink(.faint)
        hint.setContentHuggingPriority(.required, for: .horizontal)
        return hint
    }

    static func moveFocus(
        stops: [NSView], from anchor: Int?, delta: Int, wrap: Bool = false, holding fillSlide: RowFillSlide? = nil,
        scrollTarget: (NSView) -> NSView
    ) {
        guard let next = KeyboardFocus.step(from: anchor, delta: delta, count: stops.count, wrap: wrap)
        else { return }
        let target = stops[next]
        target.window?.makeFirstResponder(target)
        let travel: KeyboardFocus.Travel =
            switch anchor {
            case .some(let from) where next < from: .up
            case .some: .down
            case nil: .unknown
            }
        let revealed = scrollTarget(target)
        let reveal = { KeyboardFocus.reveal(revealed, among: stops, travelling: travel) }
        if let fillSlide { fillSlide.holdInViewport(while: reveal) } else { reveal() }
    }

}

private final class OpenHint: NSStackView, ThemeReapplying {
    private let label = NSTextField(labelWithString: "Open")

    init() {
        super.init(frame: .zero)
        orientation = .horizontal
        alignment = .centerY
        spacing = ChromeMetrics.Spacing.s4
        label.font = ChromeType.font(.caption, weight: .medium)
        addArrangedSubview(KeycapView(shortcut: "Return"))
        addArrangedSubview(label)
        reapplyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func reapplyTheme() { label.textColor = Theme.current.chrome.ink(.faint) }
}

final class ResetFlashLabel: NSTextField, ThemeReapplying {
    private var hideTimer: DispatchWorkItem?
    var onVisibilityChange: ((Bool) -> Void)?

    init() {
        super.init(frame: .zero)
        isEditable = false
        isSelectable = false
        isBordered = false
        drawsBackground = false
        font = ChromeType.font(.caption, weight: .medium)
        textColor = Theme.current.chrome.positive.nsColor
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func flash(_ text: String) {
        stringValue = text
        isHidden = false
        onVisibilityChange?(true)
        let hide = DispatchWorkItem { [weak self] in
            self?.isHidden = true
            self?.onVisibilityChange?(false)
        }
        hideTimer?.cancel()
        hideTimer = hide
        DispatchQueue.main.asyncAfter(deadline: .now() + Motion.Linger.notice, execute: hide)
    }

    func reapplyTheme() {
        textColor = Theme.current.chrome.positive.nsColor
    }
}
