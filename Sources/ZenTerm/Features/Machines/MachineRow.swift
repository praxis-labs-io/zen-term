import AppKit
import TerminalKit

final class MachineRow: SettingsFocusRow {
    let machineID: String
    private let statusLabel: NSTextField
    private var state: TerminalKit.Machine.State

    init(_ machine: TerminalKit.Machine) {
        machineID = machine.id
        state = machine.state
        let label = NSTextField(labelWithString: "")
        label.font = ChromeType.font(.small)
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        statusLabel = label
        super.init(
            Content(title: machine.name, subtitle: machine.target.isEmpty ? nil : machine.target),
            accessories: [label])
        setAccessibilityLabel("Edit \(machine.name)")
        showState()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func setState(_ state: TerminalKit.Machine.State) {
        guard state != self.state else { return }
        self.state = state
        showState()
    }

    override func reapplyTheme() {
        statusLabel.textColor = Theme.current.chrome.ink(.muted)
        super.reapplyTheme()
    }

    #if DEBUG
        var renderedStateForTesting: (word: String, ink: NSColor?) {
            (statusLabel.stringValue, statusLabel.textColor)
        }

    #endif

    private func showState() {
        statusLabel.stringValue = state.word
        statusLabel.textColor = Theme.current.chrome.ink(.muted)
        setAccessibilityValue(state.word)
    }
}
