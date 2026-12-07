import AppKit

final class WorkspacePickerHostRowView: SelectableRowView {
    let host: SSHHostID
    let state: WorkspacePickerList.State?

    init(host: SSHHostID, status: SSHHostStatus, state: WorkspacePickerList.State?) {
        self.host = host
        self.state = state
        super.init(
            Content(
                title: GeneralConfig.current.displayName(of: host), titleSuffix: state?.rawValue,
                leading: .process(.host)))
        setStatus(status)
    }

    func setStatus(_ status: SSHHostStatus) {
        var next = content
        next.leading = .process(status.chip)
        render(next)
        setAccessibilityValue([status.word, state?.rawValue].compactMap { $0 }.joined(separator: ", "))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}
