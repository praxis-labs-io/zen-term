import AppKit

// A faint heading over one workspace's agents: the workspace on the left, its machine on the right when there are several.
final class SidebarAgentHeading: NSView {
    private let workspace = SectionCaption("")
    private let machine = SectionCaption("")

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        for caption in [workspace, machine] {
            caption.isFaint = true
            caption.lineBreakMode = .byTruncatingTail
            addSubview(caption)
        }
        workspace.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        machine.setContentCompressionResistancePriority(.defaultLow - 1, for: .horizontal)
        machine.setContentHuggingPriority(.required, for: .horizontal)
        let inset = ChromeMetrics.Spacing.controlInset
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: SidebarView.captionHeight),
            workspace.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            machine.leadingAnchor.constraint(
                greaterThanOrEqualTo: workspace.trailingAnchor, constant: ChromeMetrics.Spacing.s8),
            machine.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
            workspace.centerYAnchor.constraint(equalTo: centerYAnchor),
            machine.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func render(_ group: AgentGroups.Group) {
        workspace.text = group.place.name
        machine.text = group.machine ?? ""
        machine.isHidden = group.machine == nil
    }
}
