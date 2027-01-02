import AppKit
import TerminalKit
import ZenTermCore

final class MachineRow: SettingsFocusRow {
    let machineID: String
    private let statusLabel: NSTextField
    private var state: TerminalKit.Machine.State

    init(_ machine: TerminalKit.Machine, editable: Bool = true) {
        machineID = machine.id
        state = machine.state
        let label = NSTextField(labelWithString: "")
        label.font = ChromeType.font(.small)
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        statusLabel = label
        let title = MachineAppearance.title(of: machine)
        super.init(
            Content(
                title: title,
                subtitle: machine.target.isEmpty ? nil : machine.target,
                subtitleFace: .mono, trailing: editable ? .chevron : nil),
            accessories: [label])
        setAccessibilityLabel("Edit \(title)")
        showState()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func setState(_ state: TerminalKit.Machine.State) {
        guard state != self.state else { return }
        self.state = state
        showState()
    }

    override func reapplyTheme() {
        showState()
        super.reapplyTheme()
    }

    #if DEBUG
        var renderedStateForTesting: (word: String, ink: NSColor?) {
            (statusLabel.stringValue, statusLabel.textColor)
        }

    #endif

    private func showState() {
        statusLabel.stringValue = state.word
        statusLabel.textColor = state.ink(in: Theme.current.chrome)
        setAccessibilityValue(state.word)
    }
}
