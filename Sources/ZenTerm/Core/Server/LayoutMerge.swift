import Foundation
import LayoutKit
import WorktreeKit

// Reapplies this Mac's change since `base` onto the stored copy another writer changed, by workspace and tab.
nonisolated enum LayoutMerge {
    static func merged(base: LayoutDocument, mine: LayoutDocument, stored: LayoutDocument) -> LayoutDocument {
        let workspaces = returningReopenedTerminals(
            mergedList(
                base: base.workspaces, mine: mine.workspaces, stored: stored.workspaces, key: \.key,
                merge: mergedWorkspace)
        ).filter { !$0.tabs.isEmpty }
        return LayoutDocument(
            workspaces: workspaces, core: changed(base: base.core, mine: mine.core, stored: stored.core))
    }

    // An app reopens a tab it reads as gone while another app may still hold that tab unwritten, so the tab wins here.
    private static func returningReopenedTerminals(_ workspaces: [LayoutDocument.Workspace])
        -> [LayoutDocument.Workspace]
    {
        let held = Dictionary(
            workspaces.flatMap(\.tabs).map { tab in
                (LayoutRestore.Orphan.reopenedKey(of: tab.key), Set(tab.terminals.compactMap(\.terminal)))
            }
        ) { first, _ in first }
        return workspaces.map { workspace in
            var workspace = workspace
            workspace.tabs = workspace.tabs.compactMap { tab in
                guard let returned = held[tab.key] else { return tab }
                let isReturned = { (pane: LayoutDocument.Terminal) in pane.terminal.map(returned.contains) ?? false }
                guard tab.terminals.contains(where: isReturned) else { return tab }
                guard let panes = tab.panes.removing(returned) else { return nil }
                var tab = tab
                tab.panes = panes
                tab.drawers.bottom = tab.drawers.bottom.flatMap { isReturned($0) ? nil : $0 }
                tab.drawers.right = tab.drawers.right.flatMap { isReturned($0) ? nil : $0 }
                tab.floats.removeAll { isReturned($0.pane) }
                return tab
            }
            return workspace
        }
    }

    private static func mergedWorkspace(
        base: LayoutDocument.Workspace?, mine: LayoutDocument.Workspace, stored: LayoutDocument.Workspace
    ) -> LayoutDocument.Workspace {
        let tabs = mergedList(
            base: base?.tabs ?? [], mine: mine.tabs, stored: stored.tabs, key: \.key,
            merge: mergedTab)
        guard let base else {
            var workspace = mine
            workspace.tabs = tabs
            return workspace
        }
        return LayoutDocument.Workspace(
            key: stored.key,
            folder: changed(base: base.folder, mine: mine.folder, stored: stored.folder),
            configured: changed(base: base.configured, mine: mine.configured, stored: stored.configured),
            name: changed(base: base.name, mine: mine.name, stored: stored.name),
            pinnedName: changed(base: base.pinnedName, mine: mine.pinnedName, stored: stored.pinnedName),
            worktree: changed(base: base.worktree, mine: mine.worktree, stored: stored.worktree),
            tabs: tabs)
    }

    private static func mergedTab(
        base: LayoutDocument.Tab?, mine: LayoutDocument.Tab, stored: LayoutDocument.Tab
    ) -> LayoutDocument.Tab {
        guard let base else { return mine }
        let layout = base.withoutPageSessionStates == mine.withoutPageSessionStates ? stored : mine
        let before = base.pagesByToken
        let local = mine.pagesByToken
        let remote = stored.pagesByToken
        return layout.mapTerminals { terminal in
            guard let page = terminal.page, let token = page.token else { return terminal }
            let localPage = local[token]
            let remotePage = remote[token]
            var terminal = terminal
            if let localPage, localPage.url == page.url, localPage != before[token], let state = localPage.sessionState
            {
                terminal.page?.sessionState = state
            } else if let remotePage, remotePage.url == page.url {
                terminal.page?.sessionState = remotePage.sessionState
            }
            return terminal
        }
    }

    private static func changed<Value: Equatable>(base: Value, mine: Value, stored: Value) -> Value {
        base == mine ? stored : mine
    }

    private static func mergedList<Item>(
        base: [Item], mine: [Item], stored: [Item], key: (Item) -> UUID, merge: (Item?, Item, Item) -> Item
    ) -> [Item] {
        let baseByKey = Dictionary(base.map { (key($0), $0) }) { first, _ in first }
        let mineKeys = Set(mine.map(key))
        let storedByKey = Dictionary(stored.map { (key($0), $0) }) { first, _ in first }
        let moved = movedKeys(from: base.map(key), to: mine.map(key))

        var result = stored.filter { mineKeys.contains(key($0)) || baseByKey[key($0)] == nil }
        for (index, item) in mine.enumerated() {
            let itemKey = key(item)
            let baseItem = baseByKey[itemKey]
            let storedItem = storedByKey[itemKey]
            if baseItem != nil && storedItem == nil { continue }
            let merged = storedItem.map { merge(baseItem, item, $0) } ?? item
            if let at = result.firstIndex(where: { key($0) == itemKey }) {
                guard baseItem == nil || moved.contains(itemKey) else {
                    result[at] = merged
                    continue
                }
                result.remove(at: at)
            }
            let placed = Dictionary(result.enumerated().map { (key($1), $0) }) { first, _ in first }
            let predecessor = mine[..<index].reversed().first { placed[key($0)] != nil }
            result.insert(merged, at: predecessor.flatMap { placed[key($0)] }.map { $0 + 1 } ?? 0)
        }
        return result
    }

    private static func movedKeys(from before: [UUID], to after: [UUID]) -> Set<UUID> {
        let shared = Set(before).intersection(after)
        let old = before.filter(shared.contains)
        let new = after.filter(shared.contains)
        guard old != new else { return [] }
        var lengths = Array(repeating: Array(repeating: 0, count: new.count + 1), count: old.count + 1)
        for i in stride(from: old.count - 1, through: 0, by: -1) {
            for j in stride(from: new.count - 1, through: 0, by: -1) {
                lengths[i][j] = old[i] == new[j] ? lengths[i + 1][j + 1] + 1 : max(lengths[i + 1][j], lengths[i][j + 1])
            }
        }
        var kept = Set<UUID>()
        var i = 0
        var j = 0
        while i < old.count && j < new.count {
            if old[i] == new[j] {
                kept.insert(old[i])
                i += 1
                j += 1
            } else if lengths[i + 1][j] >= lengths[i][j + 1] {
                i += 1
            } else {
                j += 1
            }
        }
        return shared.subtracting(kept)
    }
}

nonisolated extension LayoutDocument.Pane {
    fileprivate func removing(_ addresses: Set<String>) -> LayoutDocument.Pane? {
        switch self {
        case .leaf(let terminal): return terminal.terminal.map(addresses.contains) == true ? nil : self
        case .split(let axis, let ratio, let a, let b):
            guard let a = a.removing(addresses) else { return b.removing(addresses) }
            guard let b = b.removing(addresses) else { return a }
            return .split(axis: axis, ratio: ratio, a: a, b: b)
        }
    }
}
