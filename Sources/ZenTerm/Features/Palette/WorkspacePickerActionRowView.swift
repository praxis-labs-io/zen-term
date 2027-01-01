import AppKit
import ZenTermCore

final class WorkspacePickerActionRowView: SelectableRowView {
    enum Emphasis {
        // New Workspace holds the default selection, so it reads as a row rather than a footnote.
        case listed
        case quiet

        var ink: InkLevel { self == .listed ? .normal : .muted }
    }

    init(icon: ProcessIcon, title: String, shortcut: String?, emphasis: Emphasis = .quiet) {
        super.init(
            Content(
                title: title, leading: .process(icon), trailing: shortcut.map { .keycap($0) },
                ink: emphasis.ink))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}
