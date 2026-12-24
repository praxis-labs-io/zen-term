import AppKit

// Centers the group at its height without row messages, so a message grows it downward and moves nothing above.
final class AgentOptInColumn: NSView {
    private typealias Space = ChromeMetrics.Spacing
    private let viewport = NSLayoutGuide()

    init(heading: NSView, commands: NSView, rows: [AgentOptInRow], note: NSView) {
        super.init(frame: .zero)
        let list = NSStackView(views: rows + [note])
        list.orientation = .vertical
        list.spacing = 0
        list.setCustomSpacing(Space.s16, after: rows[rows.count - 1])
        for view in [heading, commands, list] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        let resting = NSLayoutGuide()
        for guide in [viewport, resting] { addLayoutGuide(guide) }
        let width = list.widthAnchor.constraint(equalToConstant: ChromeMetrics.Modal.standard)
        width.priority = .defaultLow + 1
        let commandWidth = commands.widthAnchor.constraint(equalToConstant: ChromeMetrics.Modal.wide)
        commandWidth.priority = .defaultLow + 1
        let centered = resting.centerYAnchor.constraint(equalTo: viewport.centerYAnchor)
        centered.priority = .defaultLow + 1
        var constraints = [
            viewport.topAnchor.constraint(equalTo: topAnchor),
            resting.topAnchor.constraint(equalTo: heading.topAnchor),
            centered,
            heading.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: Space.s32),
            heading.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Space.s32),
            heading.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Space.s32),
            commands.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: Space.s32),
            commands.centerXAnchor.constraint(equalTo: centerXAnchor),
            commands.leadingAnchor.constraint(greaterThanOrEqualTo: heading.leadingAnchor),
            commandWidth,
            list.topAnchor.constraint(equalTo: commands.bottomAnchor, constant: Space.s24),
            list.centerXAnchor.constraint(equalTo: centerXAnchor),
            list.leadingAnchor.constraint(greaterThanOrEqualTo: heading.leadingAnchor),
            list.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -Space.s32),
            width,
        ]
        var end = list.topAnchor
        for height in rows.map(\.resting.heightAnchor) + [note.heightAnchor] {
            let part = NSLayoutGuide()
            addLayoutGuide(part)
            constraints.append(part.topAnchor.constraint(equalTo: end))
            constraints.append(part.heightAnchor.constraint(equalTo: height))
            end = part.bottomAnchor
        }
        constraints.append(resting.bottomAnchor.constraint(equalTo: end, constant: Space.s16))
        constraints += (rows + [note]).map { $0.widthAnchor.constraint(equalTo: list.widthAnchor) }
        NSLayoutConstraint.activate(constraints)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, let clip = enclosingScrollView?.contentView else { return }
        viewport.heightAnchor.constraint(equalTo: clip.heightAnchor).isActive = true
    }
}
