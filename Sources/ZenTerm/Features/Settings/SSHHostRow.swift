import AppKit

final class SSHHostRow: SettingsFocusRow {
    let host: String
    private let statusLabel: NSTextField
    private var status: SSHHostStatus

    init(host: String, title: String, subtitle: String?, status: SSHHostStatus) {
        self.host = host
        self.status = status
        let label = NSTextField(labelWithString: "")
        label.font = ChromeType.font(.small)
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        statusLabel = label
        super.init(Content(title: title, subtitle: subtitle), accessories: [label])
        setAccessibilityLabel("Edit \(title)")
        showStatus()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func setStatus(_ status: SSHHostStatus) {
        guard status != self.status else { return }
        self.status = status
        showStatus()
    }

    override func reapplyTheme() {
        statusLabel.textColor = Theme.current.chrome.ink(.muted)
        super.reapplyTheme()
    }

    #if DEBUG
        var renderedStatusForTesting: (word: String, ink: NSColor?) {
            (statusLabel.stringValue, statusLabel.textColor)
        }

        var statusFrameInRowForTesting: NSRect { statusLabel.convert(statusLabel.bounds, to: self) }
    #endif

    private func showStatus() {
        statusLabel.stringValue = status.word
        statusLabel.textColor = Theme.current.chrome.ink(.muted)
        setAccessibilityValue(status.word)
    }
}
