import AppKit

// A faint heading over one workspace's agents, followed by its machine when there are several, as the collapsed
// sidebar writes a worktree after its workspace.
final class SidebarAgentHeading: NSView {
    private let workspace = SectionCaption("")

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        workspace.isFaint = true
        workspace.lineBreakMode = .byTruncatingTail
        workspace.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addSubview(workspace)
        let inset = ChromeMetrics.Spacing.controlInset
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: SidebarView.captionHeight),
            workspace.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            workspace.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -inset),
            workspace.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func render(_ group: AgentGroups.Group) {
        workspace.text = group.machine.map { "\(group.place.name) / \($0)" } ?? group.place.name
    }
}
