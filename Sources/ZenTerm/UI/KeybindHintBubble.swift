import AppKit
import ZenTermCore

final class KeybindHintBubble: ShadowCardView, ThemeReapplying {
    private static let insets = ChromeMetrics.Spacing.modalInsets
    private static let gap = ChromeMetrics.Spacing.s6
    private static let resetSlot = ChromeMetrics.Height.control + ChromeMetrics.Spacing.s8

    private let canRemove: Bool
    private let previewHost = NSView()
    private let previewBox = NSView()
    private var previewGlyph = ""
    private let noteLabel = NSTextField(wrappingLabelWithString: "")
    private(set) var errorText: String?
    private static let removeHint = HintFooter.Hint(keys: "⌫", label: "Remove")
    private static let cancelHint = HintFooter.Hint(keys: "⎋", label: "Cancel")
    private static let takeHint = HintFooter.Hint(keys: "⏎", label: "Take")
    // The input row runs both hints' length, whichever show; a reset button takes its room from the input.
    private let footer = HintFooter([removeHint, cancelHint], inset: insets.left, side: .leading)
    /// Hidden until a host asks: the tool-float form shares this popover and has no defaults.
    private lazy var resetButton = IconButton(
        symbol: "arrow.uturn.backward",
        size: NSSize(width: ChromeMetrics.Height.control, height: ChromeMetrics.Height.control),
        pointSize: ChromeMetrics.Icon.sm,
        accessibilityLabel: "Reset to default", restsFilled: true
    ) { [weak self] in self?.onResetToDefault?() }
    var onResetToDefault: (() -> Void)?
    private var originPins: (leading: NSLayoutConstraint, edge: NSLayoutConstraint)?
    private weak var anchor: NSView?

    init(canRemove: Bool = true) {
        self.canRemove = canRemove
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let contentWidth = footer.hintsWidth
        if !canRemove { footer.setHints([Self.cancelHint]) }
        CardChrome.apply(to: self, tier: .overlay)

        previewBox.wantsLayer = true
        previewBox.layer?.cornerRadius = ChromeMetrics.Radius.control
        previewBox.layer?.borderWidth = ChromeMetrics.Border.width
        previewBox.translatesAutoresizingMaskIntoConstraints = false
        previewHost.translatesAutoresizingMaskIntoConstraints = false
        previewBox.addSubview(previewHost)

        noteLabel.font = ChromeType.font(.caption, weight: .medium)
        noteLabel.alignment = .center
        noteLabel.preferredMaxLayoutWidth = contentWidth - Self.resetSlot
        noteLabel.isHidden = true

        previewBox.setContentHuggingPriority(.defaultLow, for: .horizontal)
        resetButton.setContentHuggingPriority(.required, for: .horizontal)
        let inputRow = NSStackView(views: [previewBox, resetButton])
        inputRow.orientation = .horizontal
        inputRow.alignment = .centerY
        inputRow.spacing = ChromeMetrics.Spacing.s8
        inputRow.distribution = .fill

        let previewGroup = NSStackView(views: [inputRow, noteLabel])
        previewGroup.orientation = .vertical
        previewGroup.alignment = .leading
        previewGroup.spacing = ChromeMetrics.Spacing.s4

        let content = NSStackView(views: [previewGroup])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = ChromeMetrics.Spacing.modalSectionGap
        content.edgeInsets = Self.insets
        content.translatesAutoresizingMaskIntoConstraints = false

        let card = NSStackView(views: [content, footer])
        card.orientation = .vertical
        card.alignment = .leading
        card.spacing = 0
        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)

        NSLayoutConstraint.activate([
            content.widthAnchor.constraint(equalTo: card.widthAnchor),
            footer.widthAnchor.constraint(equalTo: card.widthAnchor),
            widthAnchor.constraint(equalToConstant: Self.insets.left + contentWidth + Self.insets.right),
            inputRow.widthAnchor.constraint(equalToConstant: contentWidth),
            previewGroup.widthAnchor.constraint(equalTo: inputRow.widthAnchor),
            previewBox.heightAnchor.constraint(equalToConstant: ChromeMetrics.Height.control),
            noteLabel.widthAnchor.constraint(equalTo: inputRow.widthAnchor),
            previewHost.centerXAnchor.constraint(equalTo: previewBox.centerXAnchor),
            previewHost.centerYAnchor.constraint(equalTo: previewBox.centerYAnchor),
            previewHost.leadingAnchor.constraint(
                greaterThanOrEqualTo: previewBox.leadingAnchor, constant: ChromeMetrics.Spacing.s10),
            previewHost.trailingAnchor.constraint(
                lessThanOrEqualTo: previewBox.trailingAnchor, constant: -ChromeMetrics.Spacing.s10),
            card.leadingAnchor.constraint(equalTo: leadingAnchor),
            card.trailingAnchor.constraint(equalTo: trailingAnchor),
            card.topAnchor.constraint(equalTo: topAnchor),
            card.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        resetButton.isHidden = true
        setPreview("")
        paintColors()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        originPins = nil
    }

    func place(near anchor: NSView, placement: ListPopover.Placement = .besideAnchor) {
        switch placement {
        case .besideAnchor, .atPointer:
            self.anchor = anchor
            reposition()
        case .aboveTrailing(_, let inset):
            pin(above: anchor, inset: inset)
        }
    }

    // Constraints, so it follows the anchor and a note grows it upward. In a short window the bottom gives way, at a
    // priority below the anchor's own layout.
    private func pin(above anchor: NSView, inset: CGFloat) {
        guard let host = superview else { return }
        let bottom = bottomAnchor.constraint(equalTo: anchor.topAnchor, constant: -ListPopover.gap)
        bottom.priority = .fittingSizeCompression
        NSLayoutConstraint.activate([
            rightAnchor.constraint(equalTo: anchor.rightAnchor, constant: -inset),
            topAnchor.constraint(greaterThanOrEqualTo: host.topAnchor, constant: ListPopover.margin),
            bottom,
        ])
    }

    private func reposition() {
        guard let anchor, let host = superview else { return }
        let pins = originPins ?? makeOriginPins(in: host)
        originPins = pins
        layoutSubtreeIfNeeded()
        let origin = HoverCardView.placementFrame(
            size: fittingSize, anchor: anchor.convert(anchor.bounds, to: host), in: host, gap: Self.gap
        ).origin
        pins.leading.constant = origin.x
        pins.edge.constant = host.isFlipped ? origin.y : -origin.y
        host.layoutSubtreeIfNeeded()
    }

    private func makeOriginPins(in host: NSView) -> (leading: NSLayoutConstraint, edge: NSLayoutConstraint) {
        let pins = (
            leading: leadingAnchor.constraint(equalTo: host.leadingAnchor),
            edge: host.isFlipped
                ? topAnchor.constraint(equalTo: host.topAnchor) : bottomAnchor.constraint(equalTo: host.bottomAnchor)
        )
        NSLayoutConstraint.activate([pins.leading, pins.edge])
        return pins
    }

    func reapplyTheme() {
        CardChrome.reapplyTheme(to: self, tier: .overlay)
        paintColors()
        setPreview(previewGlyph)
    }

    private func paintColors() {
        let chrome = Theme.current.chrome
        previewBox.layer?.backgroundColor = chrome.fill(.rest).cgColor
        previewBox.layer?.borderColor = chrome.accent.nsColor.cgColor
        noteLabel.textColor = errorText != nil ? chrome.destructive.nsColor : chrome.positive.nsColor
    }

    func setPreview(_ glyph: String) {
        previewGlyph = glyph
        for subview in previewHost.subviews { subview.removeFromSuperview() }
        let content: NSView
        if glyph.isEmpty {
            let label = NSTextField(labelWithString: "Press keys…")
            label.font = ChromeType.font(.small)
            label.textColor = Theme.current.chrome.ink(.muted)
            content = label
        } else {
            content = KeycapView(shortcut: glyph, style: .plain)
        }
        content.translatesAutoresizingMaskIntoConstraints = false
        previewHost.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: previewHost.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: previewHost.trailingAnchor),
            content.topAnchor.constraint(equalTo: previewHost.topAnchor),
            content.bottomAnchor.constraint(equalTo: previewHost.bottomAnchor),
        ])
        reposition()
    }

    var previewedChordForTesting: String? {
        (previewHost.subviews.first as? KeycapView)?.shortcut
    }

    func showError(_ text: String) {
        errorText = text
        footer.setHints(canRemove ? [Self.removeHint, Self.cancelHint] : [Self.cancelHint])
        showNote(text)
    }

    func showConflict(chord: KeyChord, owner: KeyAction, keepsOtherShortcuts: Bool) {
        let note =
            keepsOtherShortcuts
            ? "\(CommandCatalog.title(for: owner)) will lose \(chord.displayGlyph)."
            : "\(CommandCatalog.title(for: owner)) will have no shortcut."
        errorText = note
        footer.setHints([Self.takeHint, Self.cancelHint])
        showNote(note)
    }

    func clearError() {
        guard errorText != nil else { return }
        errorText = nil
        footer.setHints(canRemove ? [Self.removeHint, Self.cancelHint] : [Self.cancelHint])
        noteLabel.isHidden = true
        reposition()
    }

    func setCanResetToDefault(_ canReset: Bool) {
        resetButton.isHidden = !canReset
        reposition()
    }

    func showInstructions() {
        guard errorText == nil else { return }
        noteLabel.isHidden = true
        reposition()
    }

    func showSuccess(_ text: String) {
        errorText = nil
        footer.setHints(canRemove ? [Self.removeHint, Self.cancelHint] : [Self.cancelHint])
        showNote(text)
    }

    private func showNote(_ text: String) {
        noteLabel.stringValue = text
        noteLabel.isHidden = false
        paintColors()
        reposition()
    }
}
