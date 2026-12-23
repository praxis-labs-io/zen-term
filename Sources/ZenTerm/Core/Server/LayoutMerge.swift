import Foundation
import LayoutKit
import WorktreeKit

// Reapplies this Mac's change since `base` onto the stored copy another writer changed, by workspace, tab and pane.
nonisolated enum LayoutMerge {
    static func merged(base: LayoutDocument, mine: LayoutDocument, stored: LayoutDocument) -> LayoutDocument {
        let workspaces = holdingPanesOnce(
            mergedList(
                base: base.workspaces, mine: mine.workspaces, stored: stored.workspaces, key: \.key,
                merge: mergedWorkspace, added: addedWorkspace), asIn: stored.workspaces, since: base.workspaces
        ).filter { !$0.tabs.isEmpty }
        let moved = movedKeys(from: base.workspaces.map(\.key), to: mine.workspaces.map(\.key))
        return LayoutDocument(
            workspaces: gatheringBlocks(workspaces, around: moved, openHere: Set(mine.workspaces.map(\.key))),
            core: changed(base: base.core, mine: mine.core, stored: stored.core))
    }

    private static func holdingPanesOnce(
        _ workspaces: [LayoutDocument.Workspace], asIn stored: [LayoutDocument.Workspace],
        since base: [LayoutDocument.Workspace]
    ) -> [LayoutDocument.Workspace] {
        var tabs = LayoutTabMerge.holdingOnce(
            workspaces.flatMap(\.tabs), asIn: stored.flatMap(\.tabs), since: base.flatMap(\.tabs))[...]
        return workspaces.map { workspace in
            var held = workspace
            held.tabs = tabs.prefix(workspace.tabs.count).compactMap { $0 }
            tabs = tabs.dropFirst(workspace.tabs.count)
            return held
        }
    }

    // A folder and its worktrees go where this Mac moved them, and a worktree opened elsewhere follows after them.
    private static func gatheringBlocks(
        _ workspaces: [LayoutDocument.Workspace], around moved: Set<UUID>, openHere: Set<UUID>
    ) -> [LayoutDocument.Workspace] {
        let blocks = WorkspaceOrder.blocks(
            of: workspaces,
            folder: {
                WorkspaceOrder.groupFolder(
                    worktreeOf: $0.worktree.map { URL(fileURLWithPath: $0.parentFolder) },
                    isConfigured: $0.configured, folder: URL(fileURLWithPath: $0.folder))
            }, isWorktree: { $0.worktree != nil })
        var followers: Set<UUID> = []
        var led: [UUID: [LayoutDocument.Workspace]] = [:]
        for block in blocks {
            guard let anchor = block.first(where: { moved.contains($0.key) }) else { continue }
            let rest = block.filter { openHere.contains($0.key) } + block.filter { !openHere.contains($0.key) }
            led[anchor.key] = rest
            followers.formUnion(rest.map(\.key).filter { $0 != anchor.key })
        }
        return workspaces.filter { !followers.contains($0.key) }.flatMap { led[$0.key] ?? [$0] }
    }

    private static func mergedWorkspace(
        base: LayoutDocument.Workspace?, mine: LayoutDocument.Workspace, stored: LayoutDocument.Workspace
    ) -> LayoutDocument.Workspace {
        let tabs = mergedList(
            base: base?.tabs ?? [], mine: mine.tabs, stored: stored.tabs, key: \.key,
            merge: mergedTab, added: LayoutTabMerge.added)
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

    private static func addedWorkspace(
        to base: LayoutDocument.Workspace, by workspace: LayoutDocument.Workspace,
        shownElsewhere: [LayoutDocument.Workspace]
    ) -> LayoutDocument.Workspace? {
        let before = Dictionary(base.tabs.map { ($0.key, $0) }) { first, _ in first }
        let elsewhere = shownElsewhere.flatMap(\.tabs)
        var added = workspace
        added.tabs = workspace.tabs.compactMap { tab in
            guard let base = before[tab.key] else { return tab }
            return LayoutTabMerge.added(to: base, by: tab, shownElsewhere: elsewhere)
        }
        return added.tabs.isEmpty ? nil : added
    }

    private static func mergedTab(
        base: LayoutDocument.Tab?, mine: LayoutDocument.Tab, stored: LayoutDocument.Tab
    ) -> LayoutDocument.Tab? {
        guard let layout = LayoutTabMerge.merged(base: base, mine: mine, stored: stored) else { return nil }
        let before = base?.pagesByToken ?? [:]
        let local = mine.pagesByToken
        let remote = stored.pagesByToken
        let navigatedElsewhere = stored.pageTerminalsByToken.filter { token, terminal in
            guard let theirs = terminal.page?.agentNavigation else { return false }
            return theirs != before[token]?.agentNavigation
                && local[token]?.agentNavigation == before[token]?.agentNavigation
        }
        return layout.mapTerminals { terminal in
            guard let page = terminal.page, let token = page.token else { return terminal }
            if let navigated = navigatedElsewhere[token], navigated.page?.agentID == page.agentID { return navigated }
            let localPage = local[token]
            let remotePage = remote[token]
            var terminal = terminal
            if let localPage, localPage.matchesSession(of: page), localPage != before[token],
                let state = localPage.sessionState
            {
                terminal.page?.sessionState = state
            } else if let remotePage, remotePage.matchesSession(of: page) {
                terminal.page?.sessionState = remotePage.sessionState
            }
            return terminal
        }
    }

    private static func changed<Value: Equatable>(base: Value, mine: Value, stored: Value) -> Value {
        base == mine ? stored : mine
    }

    // `added` answers what one side put in an item the other side removed, so a removal never takes what it never saw.
    private static func mergedList<Item>(
        base: [Item], mine: [Item], stored: [Item], key: (Item) -> UUID, merge: (Item?, Item, Item) -> Item?,
        added: (_ base: Item, _ changed: Item, _ otherSide: [Item]) -> Item?
    ) -> [Item] {
        let baseByKey = Dictionary(base.map { (key($0), $0) }) { first, _ in first }
        let mineKeys = Set(mine.map(key))
        let storedByKey = Dictionary(stored.map { (key($0), $0) }) { first, _ in first }
        let moved = movedKeys(from: base.map(key), to: mine.map(key))

        var result = stored.compactMap { item in
            guard !mineKeys.contains(key(item)), let before = baseByKey[key(item)] else { return item }
            return added(before, item, mine)
        }
        for (index, item) in mine.enumerated() {
            let itemKey = key(item)
            let baseItem = baseByKey[itemKey]
            let storedItem = storedByKey[itemKey]
            let merged: Item?
            if let storedItem {
                merged = merge(baseItem, item, storedItem)
            } else if let baseItem {
                merged = added(baseItem, item, stored)
            } else {
                merged = item
            }
            guard let merged else {
                result.removeAll { key($0) == itemKey }
                continue
            }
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
