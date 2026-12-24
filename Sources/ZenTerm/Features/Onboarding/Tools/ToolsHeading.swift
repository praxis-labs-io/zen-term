import AppKit

final class ToolsHeading: NSStackView, ThemeReapplying {
    private let explanation = NSTextField(labelWithString: "")
    private let row = NSStackView()
    private var keycap: KeycapView?
    private var choice: ToolsDemo.Choice

    init(_ choice: ToolsDemo.Choice) {
        self.choice = choice
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .centerX
        spacing = ChromeMetrics.Spacing.s6
        let title = ShowcaseHeading("Keep tools close at hand")
        addArrangedSubview(title)
        addArrangedSubview(row)
        title.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        explanation.font = ChromeType.Showcase.supporting
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = ChromeMetrics.Spacing.s8
        row.setHuggingPriority(.required, for: .horizontal)
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: ChromeMetrics.Height.xs).isActive = true
        row.addArrangedSubview(explanation)
        explanation.wantsLayer = true
        reapplyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show(_ choice: ToolsDemo.Choice) {
        self.choice = choice
        let shortcut = choice.shortcut
        let text = choice.explanation
        guard explanation.stringValue != text || (keycap?.shortcut ?? "") != shortcut else { return }
        if let layer = explanation.layer, explanation.stringValue != text {
            Motion.cancel(layer, keyPath: "crossfade")
            Motion.crossfade(layer)
        }
        explanation.stringValue = text
        keycap?.removeFromSuperview()
        keycap = shortcut.isEmpty ? nil : KeycapView(shortcut: shortcut)
        if let keycap { row.addArrangedSubview(keycap) }
    }

    func reapplyTheme() {
        explanation.textColor = Theme.current.chrome.ink(.subtle)
        show(choice)
    }
}
