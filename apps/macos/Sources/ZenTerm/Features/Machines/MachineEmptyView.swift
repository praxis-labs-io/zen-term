import AppKit

final class MachineEmptyView: NSView {
    enum State: Equatable {
        case ready
        case opening
        case failed(String)
        case needsUpdate

        func message(on machine: String) -> String {
            switch self {
            case .ready: "Start a shell in its home folder."
            case .opening: "Opening a workspace…"
            case .failed(let reason): reason
            case .needsUpdate: "Update ZenTerm to open workspaces on \(machine)."
            }
        }

        var buttonTitle: String? {
            switch self {
            case .ready: "New Workspace"
            case .failed: "Retry"
            case .opening, .needsUpdate: nil
            }
        }
    }

    private let machine: String
    private let content: EmptyState
    private let button: AppButton
    private let spinner = Spinner()

    var state = State.ready { didSet { if state != oldValue { render() } } }

    init(machine: String, icon: String, onNew: @escaping () -> Void) {
        self.machine = machine
        button = AppButton(variant: .primary, onTap: onNew)
        button.isKeyboardFocusable = true
        let action = NSStackView(views: [button, spinner])
        action.setHuggingPriority(.required, for: .horizontal)
        content = EmptyState(
            mark: MachineMark(symbol: icon), title: "Open a workspace on \(machine)", message: "", action: action)
        super.init(frame: .zero)
        addSubview(content)
        NSLayoutConstraint.activate([
            action.heightAnchor.constraint(greaterThanOrEqualTo: button.heightAnchor),
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.topAnchor.constraint(equalTo: topAnchor),
            content.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        render()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func takeFocus() { window?.makeFirstResponder(button.isHidden ? nil : button) }

    private func render() {
        let hadFocus = window?.firstResponder === button || window?.firstResponder === window
        content.message = state.message(on: machine)
        state.buttonTitle.map(button.setTitle)
        button.isHidden = state.buttonTitle == nil
        spinner.isHidden = state != .opening
        spinner.isSpinning = state == .opening
        if hadFocus { takeFocus() }
    }
}
