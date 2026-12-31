import Darwin
import TerminalKit
import WorktreeKit
import ZenTermCore

// A machine's part of the sidebar before it renders: its caption, whether it folds, and its rows.
struct SidebarSectionItem: Equatable {
    static let workspacesTitle = "Workspaces"
    static let noWorkspacesText = "No workspaces open"

    // The machine's id, which a rename keeps. Nil is this Mac.
    let machine: String?
    let title: String
    // What `SidebarFolds` remembers it by, and nil while it cannot fold.
    let foldKey: String?
    let isFolded: Bool
    let state: TerminalKit.Machine.State?
    let addsWorkspace: Bool
    // A line below the rows: the machine's document is newer than this app reads, or its picked tile has no rows.
    let notice: String?
    // What the machine needs a person to start, the same action the palette lists.
    let action: MachineAction?
    let rows: [SidebarRowItem]

    static func thisMacAlone(rows: [SidebarRowItem]) -> SidebarSectionItem {
        SidebarSectionItem(
            machine: nil, title: workspacesTitle, foldKey: nil, isFolded: false, state: nil, addsWorkspace: true,
            notice: nil, action: nil, rows: rows)
    }

    var displayTitle: String {
        guard GeneralConfig.current.machineTiles, machine != nil || foldKey != nil else { return title }
        return MachineAppearance.load(machine).title(title)
    }

    var isOffline: Bool { state?.isOffline == true }

    // What the caption's trailing slot holds: the add button while connected, else the machine's state.
    enum Trailing: Equatable {
        case add
        case action(MachineAction)
        case connecting
        case empty
    }

    var trailing: Trailing {
        if let action { return .action(action) }
        if state == .connecting { return .connecting }
        return addsWorkspace ? .add : .empty
    }

    static func newerLayoutNotice(_ machine: String) -> String { "Update ZenTerm to show \(machine)'s workspaces" }

    // The name zen-server gives this Mac's core: the host name up to its first dot.
    static let thisMacName: String = {
        var buffer = [CChar](repeating: 0, count: Int(MAXHOSTNAMELEN) + 1)
        guard gethostname(&buffer, buffer.count) == 0 else { return workspacesTitle }
        let name = String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
        return name.split(separator: ".").first.map(String.init) ?? workspacesTitle
    }()
}
