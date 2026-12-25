import AppKit

final class SettingsGroup: NSView, ThemeReapplying {
    let contentStack: NSStackView
    var isFilled = true { didSet { reapplyTheme() } }
    private let box: NSView
    private var contentInsets: [NSLayoutConstraint] = []

    func setFlush(_ flush: Bool) {
        let horizontal = flush ? 0 : ChromeMetrics.Spacing.s10
        let vertical = flush ? 0 : ChromeMetrics.Spacing.s4
        for (constraint, value) in zip(contentInsets, [horizontal, -horizontal, vertical, -vertical]) {
            constraint.constant = value
        }
    }

    init(title: String? = nil, preview: NSView? = nil) {
        contentStack = NSStackView()
        box = NSView()
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        contentStack.orientation = .vertical
        contentStack.alignment = .leading
        contentStack.spacing = SettingsDetail.rowGap
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        box.translatesAutoresizingMaskIntoConstraints = false
        box.wantsLayer = true

        let stack = NSStackView()
        if let title { stack.addArrangedSubview(SectionCaption(title)) }
        stack.addArrangedSubview(box)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        box.addSubview(contentStack)
        let inset = ChromeMetrics.Spacing.s4
        if let preview {
            preview.translatesAutoresizingMaskIntoConstraints = false
            box.addSubview(preview)
            NSLayoutConstraint.activate([
                preview.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: inset),
                preview.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -inset),
                preview.topAnchor.constraint(equalTo: box.topAnchor, constant: inset),
            ])
        }
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            box.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        contentInsets = [
            contentStack.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: ChromeMetrics.Spacing.s10),
            contentStack.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -ChromeMetrics.Spacing.s10),
            contentStack.topAnchor.constraint(equalTo: preview?.bottomAnchor ?? box.topAnchor, constant: inset),
            contentStack.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -inset),
        ]
        NSLayoutConstraint.activate(contentInsets)
        if let caption = stack.arrangedSubviews.first as? SectionCaption {
            stack.setCustomSpacing(SettingsDetail.captionGap, after: caption)
        }
        reapplyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func reapplyTheme() {
        if isFilled {
            box.layer?.backgroundColor = Theme.current.chrome.fill(alpha: ChromeTheme.settingsGroup).cgColor
        } else {
            box.layer?.backgroundColor = nil
        }
        if isFilled {
            box.layer?.cornerRadius = ChromeMetrics.Radius.control
        } else {
            box.layer?.cornerRadius = 0
        }
    }
}
