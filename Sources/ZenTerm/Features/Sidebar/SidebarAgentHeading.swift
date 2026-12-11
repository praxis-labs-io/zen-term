import AppKit

// A faint heading over one workspace's agents: its machine on the left and the workspace on the right when there
// are several machines, else the workspace alone.
final class SidebarAgentHeading: NSView {
    private let leading = SectionCaption("")
    private let trailing = SectionCaption("")

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        for caption in [leading, trailing] {
            caption.isFaint = true
            caption.lineBreakMode = .byTruncatingTail
            addSubview(caption)
        }
        leading.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        trailing.setContentCompressionResistancePriority(.defaultLow - 1, for: .horizontal)
        trailing.setContentHuggingPriority(.required, for: .horizontal)
        let inset = ChromeMetrics.Spacing.controlInset
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: SidebarView.captionHeight),
            leading.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            trailing.leadingAnchor.constraint(
                greaterThanOrEqualTo: leading.trailingAnchor, constant: ChromeMetrics.Spacing.s8),
            trailing.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
            leading.centerYAnchor.constraint(equalTo: centerYAnchor),
            trailing.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func render(_ group: AgentGroups.Group) {
        leading.text = group.machine ?? group.place.name
        trailing.text = group.machine == nil ? "" : group.place.name
        trailing.isHidden = group.machine == nil
    }
}
