import AppKit

final class ToolsHeading: NSStackView, ThemeReapplying {
    private let hint = NSView()
    private let row = NSStackView()
    private let explanation = NSTextField(labelWithString: "")
    private var keycap: KeycapView?
    private var choice: ToolsDemo.Choice
    private var revision = 0

    init(_ choice: ToolsDemo.Choice) {
        self.choice = choice
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .centerX
        spacing = ChromeMetrics.Spacing.s6
        let title = ShowcaseHeading("Keep tools close at hand")
        addArrangedSubview(title)
        addArrangedSubview(hint)
        hint.wantsLayer = true
        explanation.font = ChromeType.Showcase.supporting
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = ChromeMetrics.Spacing.s8
        row.setHuggingPriority(.required, for: .horizontal)
        row.addArrangedSubview(explanation)
        row.translatesAutoresizingMaskIntoConstraints = false
        hint.addSubview(row)
        NSLayoutConstraint.activate([
            title.widthAnchor.constraint(equalTo: widthAnchor),
            hint.widthAnchor.constraint(equalTo: widthAnchor),
            hint.heightAnchor.constraint(greaterThanOrEqualToConstant: ChromeMetrics.Height.xs),
            row.centerXAnchor.constraint(equalTo: hint.centerXAnchor),
            row.topAnchor.constraint(equalTo: hint.topAnchor),
            row.bottomAnchor.constraint(equalTo: hint.bottomAnchor),
        ])
        reapplyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show(_ choice: ToolsDemo.Choice) {
        guard choice != self.choice else { return }
        self.choice = choice
        guard window != nil, !Motion.isReduceMotionEnabled() else { return reapplyTheme() }
        revision += 1
        let half = Motion.fadeDuration / 2
        Motion.fade(hint, to: 0, duration: half) { [weak self, revision] in
            guard let self, self.revision == revision else { return }
            updateHint()
            Motion.fade(hint, to: 1, duration: half)
        }
    }

    private func updateHint() {
        explanation.stringValue = choice.explanation
        let shortcut = choice.shortcut
        guard (keycap?.shortcut ?? "") != shortcut else { return }
        keycap?.removeFromSuperview()
        keycap = shortcut.isEmpty ? nil : KeycapView(shortcut: shortcut)
        if let keycap { row.addArrangedSubview(keycap) }
    }

    func reapplyTheme() {
        revision += 1
        if let layer = hint.layer {
            Motion.cancel(layer, keyPath: "opacity")
            layer.opacity = 1
        }
        explanation.textColor = Theme.current.chrome.ink(.subtle)
        updateHint()
    }
}
