import AppKit

// A faint heading with a machine's name over its agents.
final class SidebarAgentHeading: NSView {
    private let caption = SectionCaption("")

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        caption.isFaint = true
        caption.lineBreakMode = .byTruncatingTail
        caption.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addSubview(caption)
        let inset = ChromeMetrics.Spacing.controlInset
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: SidebarView.captionHeight),
            caption.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            caption.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -inset),
            caption.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func render(_ title: String) { caption.text = title }
}
