import TabKit

import enum ZenTermCore.CommandId

struct TabMenu {
    let onRename: (TabID) -> Void
    let onMoveTo: (TabID) -> Void
    let onClose: (TabID) -> Void
    let onCloseOthers: (TabID) -> Void
    let canMove: (TabID) -> Bool

    // A shortcut acts on the active tab, so no other tab's menu shows one.
    func items(for tab: TabID, isActive: Bool, isOnlyTab: Bool) -> [[RowMenu.Item]] {
        func item(_ command: CommandId, _ run: @escaping (TabID) -> Void) -> RowMenu.Item {
            RowMenu.Item(
                title: CommandCatalog.title(for: .command(command)),
                shortcut: isActive ? .command(.command(command)) : nil
            ) { run(tab) }
        }
        let closeOthers = RowMenu.Item(title: CloseWarning.closeOtherTabsTitle, shortcut: nil) { onCloseOthers(tab) }
        return [
            [item(.renameTab, onRename)] + (canMove(tab) ? [item(.moveTabTo, onMoveTo)] : []),
            [item(.closeTab, onClose)] + (isOnlyTab ? [] : [closeOthers]),
        ]
    }
}
