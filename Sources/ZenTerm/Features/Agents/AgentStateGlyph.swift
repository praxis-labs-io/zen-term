import AppKit

// A sidebar row's agent state mark: a dot for blocked, done and idle, a spinner while working.
final class AgentStateGlyph: NSView {
    static let size = NSSize(width: 14, height: 16)

    let dot = StateDot()
    private let spinner = Spinner()

    // An Agents row pins the marks to its title line. A one-line row leaves them centered in this slot.
    var marks: [NSView] { [dot, spinner] }

    init(centersMarks: Bool = false) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        spinner.role = \.working
        for mark in marks {
            mark.translatesAutoresizingMaskIntoConstraints = false
            addSubview(mark)
            mark.centerXAnchor.constraint(equalTo: centerXAnchor).isActive = true
            if centersMarks { mark.centerYAnchor.constraint(equalTo: centerYAnchor).isActive = true }
        }
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Self.size.width),
            heightAnchor.constraint(equalToConstant: Self.size.height),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show(_ state: AttentionTone) {
        dot.state = state.dot
        spinner.isHidden = state != .working
        spinner.isSpinning = state == .working
    }

    var isSpinning: Bool { !spinner.isHidden && spinner.isSpinning }
}
