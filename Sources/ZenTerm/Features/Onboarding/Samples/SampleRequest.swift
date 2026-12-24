import AppKit

// What was sent to an agent, on the full-width band its terminal gives it.
final class SampleRequest: NSView, ThemeReapplying {
    init(_ text: String) {
        super.init(frame: .zero)
        wantsLayer = true
        let label = SampleText([SampleTerminal.command(text)])
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor),
            label.trailingAnchor.constraint(equalTo: trailingAnchor),
            label.topAnchor.constraint(equalTo: topAnchor),
            label.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        reapplyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func reapplyTheme() { layer?.backgroundColor = Theme.current.chrome.fill(.rest).cgColor }
}
