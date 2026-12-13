import Foundation
import LayoutKit
import WorktreeKit

// Reapplies this Mac's change since `base` onto the stored copy another writer changed, by workspace and tab.
nonisolated enum LayoutMerge {
    static func merged(base: LayoutDocument, mine: LayoutDocument, stored: LayoutDocument) -> LayoutDocument {
        let merged = mergedList(
            base: base.workspaces, mine: mine.workspaces, stored: stored.workspaces, key: \.key,
            merge: mergedWorkspace)
        let workspaces = returningReopenedTerminals(coalescingReopenedTabs(merged, stored: stored.workspaces))
            .filter { !$0.tabs.isEmpty }
        return LayoutDocument(
            workspaces: workspaces, core: changed(base: base.core, mine: mine.core, stored: stored.core))
    }

    private static func coalescingReopenedTabs(
        _ workspaces: [LayoutDocument.Workspace], stored: [LayoutDocument.Workspace]
    ) -> [LayoutDocument.Workspace] {
        let storedLocations = Dictionary(
            stored.flatMap { workspace in
                workspace.tabs.filter { LayoutRestore.Orphan.isReopenedKey($0.key) }.map { ($0.key, workspace.key) }
            }
        ) { first, _ in first }
        var reopened: [UUID: (workspace: UUID, tab: LayoutDocument.Tab)] = [:]
        for workspace in workspaces {
            for tab in workspace.tabs where LayoutRestore.Orphan.isReopenedKey(tab.key) {
                if let first = reopened[tab.key] {
                    if workspace.key == storedLocations[tab.key], workspace.key != first.workspace {
                        reopened[tab.key] = (workspace.key, mergedTab(base: nil, mine: tab, stored: first.tab))
                    } else {
                        reopened[tab.key]?.tab = mergedTab(base: nil, mine: first.tab, stored: tab)
                    }
                } else {
                    reopened[tab.key] = (workspace.key, tab)
                }
            }
        }
        return workspaces.map { workspace in
            var workspace = workspace
            workspace.tabs = workspace.tabs.compactMap { tab in
                guard LayoutRestore.Orphan.isReopenedKey(tab.key) else { return tab }
                guard reopened[tab.key]?.workspace == workspace.key else { return nil }
                return reopened.removeValue(forKey: tab.key)?.tab
            }
            return workspace
        }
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
                var tab = tab
                tab.drawers.bottom = tab.drawers.bottom.flatMap { isReturned($0) ? nil : $0 }
                tab.drawers.right = tab.drawers.right.flatMap { isReturned($0) ? nil : $0 }
                tab.floats.removeAll { isReturned($0.pane) }
                if let panes = tab.panes.removing(returned) {
                    tab.panes = panes
                } else if let bottom = tab.drawers.bottom {
                    tab.panes = .leaf(bottom)
                    tab.drawers.bottom = nil
                } else if let right = tab.drawers.right {
                    tab.panes = .leaf(right)
                    tab.drawers.right = nil
                } else if !tab.floats.isEmpty {
                    tab.panes = .leaf(tab.floats.removeFirst().pane)
                } else {
                    return nil
                }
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
        let layout: LayoutDocument.Tab
        if let base {
            if base.withoutPageSessionStates == mine.withoutPageSessionStates {
                layout = stored
            } else if LayoutRestore.Orphan.isReopenedKey(mine.key) {
                layout = mergingReopenedFloats(base: base, mine: mine, stored: stored)
            } else {
                layout = mine
            }
        } else {
            guard LayoutRestore.Orphan.isReopenedKey(mine.key) else { return mine }
            layout = addingReopenedPanes(from: stored, to: mine)
        }
        let before = base?.pagesByToken ?? [:]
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

    private static func mergingReopenedFloats(
        base: LayoutDocument.Tab, mine: LayoutDocument.Tab, stored: LayoutDocument.Tab
    ) -> LayoutDocument.Tab {
        let baseWithoutPageState = base.withoutPageSessionStates
        var mineWithoutFloatChanges = mine.withoutPageSessionStates
        mineWithoutFloatChanges.floats = baseWithoutPageState.floats
        let (preferred, other) = mineWithoutFloatChanges == baseWithoutPageState ? (stored, mine) : (mine, stored)
        let baseAddresses = Set(base.terminals.compactMap(\.terminal))
        let otherAddresses = Set(other.terminals.compactMap(\.terminal))
        let removed = baseAddresses.subtracting(otherAddresses)
        let known = baseAddresses.union(preferred.terminals.compactMap(\.terminal))
        var tab = preferred
        tab.floats.removeAll { $0.pane.terminal.map(removed.contains) == true }
        tab.floats += other.floats.filter { $0.pane.terminal.map { !known.contains($0) } == true }
        return tab
    }

    private static func addingReopenedPanes(from other: LayoutDocument.Tab, to preferred: LayoutDocument.Tab)
        -> LayoutDocument.Tab
    {
        let addresses = Set(preferred.terminals.compactMap(\.terminal))
        let collisions = Set(preferred.pagesByToken.keys).intersection(other.pagesByToken.keys)
        func isNew(_ pane: LayoutDocument.Terminal) -> Bool {
            pane.terminal.map(addresses.contains) != true
        }

        func clearingCollision(_ pane: LayoutDocument.Terminal) -> LayoutDocument.Terminal {
            guard let page = pane.page, let token = page.token, collisions.contains(token) else { return pane }
            var pane = pane
            pane.page = LayoutDocument.Page(
                url: page.url, token: nil, sessionState: page.sessionState, servedFolders: page.servedFolders)
            return pane
        }

        var tab = preferred.mapTerminals(clearingCollision)
        let other = other.mapTerminals(clearingCollision)
        if let extra = other.panes.keepingTerminals(where: isNew) {
            tab.panes = .split(axis: .vertical, ratio: 0.5, a: tab.panes, b: extra)
        }
        let drawers: [WritableKeyPath<LayoutDocument.Drawers, LayoutDocument.Terminal?>] = [\.bottom, \.right]
        for edge in drawers {
            guard let drawer = other.drawers[keyPath: edge], isNew(drawer) else { continue }
            if tab.drawers[keyPath: edge] == nil {
                tab.drawers[keyPath: edge] = drawer
            } else {
                tab.panes = .split(axis: .vertical, ratio: 0.5, a: tab.panes, b: .leaf(drawer))
            }
        }
        tab.floats += other.floats.filter { isNew($0.pane) }
        return tab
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
