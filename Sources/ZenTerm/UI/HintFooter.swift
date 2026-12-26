import AppKit

final class HintFooter: NSView, ThemeReapplying {
    static let height = ChromeMetrics.Border.width + ChromeMetrics.Height.lg

    struct Hint: Equatable {
        var keys: String?
        let label: String
    }

    final class Item: NSStackView, ThemeReapplying {
        private let label: NSTextField

        init(_ hint: Hint) {
            label = NSTextField(labelWithString: hint.label)
            label.font = ChromeType.font(.caption, weight: .medium)
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            super.init(frame: .zero)
            addArrangedSubview(label)
            if let keys = hint.keys { addArrangedSubview(KeycapView(shortcut: keys)) }
            orientation = .horizontal
            spacing = ChromeMetrics.Spacing.s6
            alignment = .centerY
            reapplyTheme()
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        func reapplyTheme() { label.textColor = Theme.current.chrome.ink(.muted) }
    }

    private let hairline = Divider()
    private let pairs = NSStackView()
    private(set) var hints: [Hint] = []
    // Returns false to leave the click to the view around the bar.
    var onHintClick: ((Hint, NSEvent) -> Bool)?

    enum Side { case leading, trailing }

    init(_ hints: [Hint], inset: CGFloat = ChromeMetrics.Spacing.modalInsets.right, side: Side = .trailing) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        addSubview(hairline)

        pairs.orientation = .horizontal
        pairs.spacing = ChromeMetrics.Spacing.s16
        pairs.alignment = .centerY
        pairs.translatesAutoresizingMaskIntoConstraints = false
        addSubview(pairs)
        setHints(hints)

        NSLayoutConstraint.activate([
            hairline.topAnchor.constraint(equalTo: topAnchor),
            hairline.leadingAnchor.constraint(equalTo: leadingAnchor),
            hairline.trailingAnchor.constraint(equalTo: trailingAnchor),
            heightAnchor.constraint(equalToConstant: Self.height),
            side == .trailing
                ? pairs.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset)
                : pairs.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            pairs.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: inset),
            pairs.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -inset),
            pairs.centerYAnchor.constraint(
                equalTo: centerYAnchor, constant: ChromeMetrics.Border.width / 2),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func setHints(_ hints: [Hint]) {
        guard hints != self.hints else { return }
        self.hints = hints
        for arrangedSubview in pairs.arrangedSubviews { arrangedSubview.removeFromSuperview() }
        for hint in hints { pairs.addArrangedSubview(Item(hint)) }
    }

    override func mouseDown(with event: NSEvent) {
        let hit = pairs.arrangedSubviews.firstIndex {
            $0.bounds.contains($0.convert(event.locationInWindow, from: nil))
        }
        guard let hit, onHintClick?(hints[hit], event) == true else { return super.mouseDown(with: event) }
    }

    var hintsWidth: CGFloat { pairs.fittingSize.width.rounded(.up) }

    func reapplyTheme() {
        for arrangedSubview in pairs.arrangedSubviews { (arrangedSubview as? Item)?.reapplyTheme() }
    }
}
