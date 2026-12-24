import Foundation
import LayoutKit

// Merges one tab pane by pane, so a pane either Mac added stays and one either Mac closed goes.
nonisolated enum LayoutTabMerge {
    typealias Tab = LayoutDocument.Tab
    typealias Pane = LayoutDocument.Pane
    typealias Terminal = LayoutDocument.Terminal

    private enum PaneIdentity: Hashable {
        case terminal(String)
        case page(Int)
        // A pane with no server terminal has only its folder and its place among the others there.
        case unserved(cwd: String?, index: Int)

        var isServed: Bool { if case .unserved = self { false } else { true } }
    }

    private typealias Identified = (id: PaneIdentity, terminal: Terminal)

    // A drawer or Scratch both sides filled keeps `mine`, and the pane `stored` put there joins the layout.
    // Nil when the two sides closed every pane between them. With no `base`, both sides added the tab.
    static func merged(base: Tab?, mine: Tab, stored: Tab) -> Tab? {
        let closed = served(base?.terminals ?? []).subtracting(
            served(mine.terminals).intersection(served(stored.terminals))
        ).subtracting(movedOutOfScratch(of: base, by: [mine, stored]))
        guard
            var panes = mergedPanes(base: base?.panes, mine: mine.panes, stored: stored.panes)
                .flatMap({ keeping($0, where: { !closed.contains($0) }) })
                ?? leftOutsideTree(base: base, mine: mine, stored: stored).map(Pane.leaf)
        else { return nil }
        var shown = served(panes.terminals).union(closed)
        func unshown(_ terminal: Terminal?) -> Terminal? {
            guard let terminal else { return nil }
            let ids = served([terminal])
            guard shown.isDisjoint(with: ids) else { return nil }
            shown.formUnion(ids)
            return terminal
        }
        let drawers = LayoutDocument.Drawers(
            bottom: unshown(
                changed(base: base?.drawers.bottom, mine: mine.drawers.bottom, stored: stored.drawers.bottom)),
            right: unshown(changed(base: base?.drawers.right, mine: mine.drawers.right, stored: stored.drawers.right)))
        let scratch = unshown(changed(base: base?.scratch, mine: mine.scratch, stored: stored.scratch))
        let floats = mergedFloats(base: base?.floats ?? [], mine: mine.floats, stored: stored.floats).filter {
            unshown($0.pane) != nil
        }
        for (id, terminal) in identified(outsideTree(stored))
        where id.isServed && shown.insert(id).inserted {
            panes = inserting(terminal, id, into: panes, asIn: stored.panes)
        }
        return Tab(
            key: stored.key, name: changed(base: base?.name, mine: mine.name, stored: stored.name), panes: panes,
            drawers: drawers, scratch: scratch, floats: floats,
            recipe: mergedRecipe(base: base, mine: mine, stored: stored, in: panes))
    }

    // An older app drops Scratch from the document it writes, so a terminal one side moved out of it is not closed by
    // the other side's lack of it.
    private static func movedOutOfScratch(of base: Tab?, by sides: [Tab]) -> Set<PaneIdentity> {
        guard let terminal = base?.scratch, terminal.page == nil else { return [] }
        let elsewhere = sides.flatMap { side in
            var side = side
            side.scratch = nil
            return side.terminals
        }
        return served([terminal]).intersection(served(elsewhere))
    }

    private static func outsideTree(_ tab: Tab) -> [Terminal] {
        [tab.drawers.bottom, tab.drawers.right, tab.scratch].compactMap { $0 }
    }

    // One side moved this pane out of the layout and the other closed the rest, so it goes back to keep the tab.
    private static func leftOutsideTree(base: Tab?, mine: Tab, stored: Tab) -> Terminal? {
        let open = served(mine.terminals).intersection(served(stored.terminals))
            .intersection(served(base?.panes.terminals ?? []))
        return (outsideTree(mine) + outsideTree(stored)).first { !served([$0]).isDisjoint(with: open) }
    }

    // What one side added to a tab the other closed, or nil when it added no pane to the tree.
    static func added(to base: Tab, by tab: Tab, shownElsewhere: [Tab]) -> Tab? {
        let before = Set(identified(base.panes.terminals).map(\.id)).union(served(base.terminals))
        let elsewhere = served(shownElsewhere.flatMap(\.terminals))
        guard let panes = keeping(tab.panes, where: { !before.contains($0) && !elsewhere.contains($0) }) else {
            return nil
        }
        let old = served(base.terminals).union(elsewhere)
        let isNew = { (terminal: Terminal) in
            let ids = served([terminal])
            return !ids.isEmpty && ids.isDisjoint(with: old)
        }
        var added = tab
        added.panes = panes
        added.drawers.bottom = tab.drawers.bottom.flatMap { isNew($0) ? $0 : nil }
        added.drawers.right = tab.drawers.right.flatMap { isNew($0) ? $0 : nil }
        added.scratch = tab.scratch.flatMap { isNew($0) ? $0 : nil }
        added.floats = tab.floats.filter { isNew($0.pane) }
        added.recipe = tab.recipe.map { recipe in
            let main = mainPane(of: tab)
            return LayoutDocument.Recipe(tab: recipe.tab, mainPane: main.flatMap { index(of: $0, in: panes) })
        }
        return added
    }

    // A page counts only when `base` has it: each Mac mints page tokens, so two new pages can share one.
    static func holdingOnce(_ tabs: [Tab], asIn stored: [Tab], since base: [Tab]) -> [Tab?] {
        let moved = { (tab: Tab) in served(tab.terminals) }
        var places: [PaneIdentity: Int] = [:]
        for tab in tabs { for id in moved(tab) { places[id, default: 0] += 1 } }
        let known = base.reduce(into: Set<PaneIdentity>()) { $0.formUnion(moved($1)) }
        let repeated = Set(places.filter { $0.value > 1 }.keys).filter { id in
            if case .page = id { known.contains(id) } else { true }
        }
        guard !repeated.isEmpty else { return tabs }
        var home: [PaneIdentity: UUID] = [:]
        for tab in stored { for id in moved(tab).intersection(repeated) where home[id] == nil { home[id] = tab.key } }
        var held: Set<PaneIdentity> = []
        return tabs.map { tab in
            let strays = moved(tab).intersection(repeated).filter { id in
                home[id].map { $0 != tab.key } ?? !held.insert(id).inserted
            }
            guard !strays.isEmpty else { return tab }
            guard let panes = keeping(tab.panes, where: { !strays.contains($0) }) else { return nil }
            let main = mainPane(of: tab)
            var kept = tab
            kept.panes = panes
            let isKept = { (terminal: Terminal) in served([terminal]).isDisjoint(with: strays) }
            kept.drawers.bottom = tab.drawers.bottom.flatMap { isKept($0) ? $0 : nil }
            kept.drawers.right = tab.drawers.right.flatMap { isKept($0) ? $0 : nil }
            kept.scratch = tab.scratch.flatMap { isKept($0) ? $0 : nil }
            kept.floats = tab.floats.filter { isKept($0.pane) }
            kept.recipe = tab.recipe.map {
                LayoutDocument.Recipe(tab: $0.tab, mainPane: main.flatMap { index(of: $0, in: panes) })
            }
            return kept
        }
    }

    private static func mergedPanes(base: Pane?, mine: Pane, stored: Pane) -> Pane? {
        if let base, same(base, mine) { return stored }
        if let base, same(base, stored) { return mine }
        if let base, let aligned = mergedAlignedTree(base: base, mine: mine, stored: stored) { return aligned }
        let before = byID(base?.terminals ?? [])
        let here = byID(mine.terminals)
        let there = byID(stored.terminals)
        var merged = keeping(
            stored, where: { before[$0] == nil || here[$0] != nil },
            mapping: { id, terminal in
                guard let mine = here[id] else { return terminal }
                return changed(base: before[id], mine: mine, stored: terminal)
            })
        for (id, terminal) in identified(mine.terminals) where before[id] == nil && there[id] == nil {
            merged = merged.map { inserting(terminal, id, into: $0, asIn: mine) } ?? .leaf(terminal)
        }
        return merged
    }

    // A divider has no persistent ID. Match the whole tree before carrying any resize across a merge.
    private static func mergedAlignedTree(base: Pane, mine: Pane, stored: Pane) -> Pane? {
        let order = identified(base.terminals).map(\.id)
        guard order.allSatisfy(\.isServed), Set(order).count == order.count,
            identified(mine.terminals).map(\.id) == order, identified(stored.terminals).map(\.id) == order
        else { return nil }
        func merge(_ base: Pane, _ mine: Pane, _ stored: Pane) -> Pane? {
            switch (base, mine, stored) {
            case (.leaf(let original), .leaf(let local), .leaf(let remote)):
                return .leaf(changed(base: original, mine: local, stored: remote))
            case (
                .split(let axis, let original, let a, let b),
                .split(let localAxis, let local, let localA, let localB),
                .split(let remoteAxis, let remote, let remoteA, let remoteB)
            ):
                guard axis == localAxis, axis == remoteAxis, let first = merge(a, localA, remoteA),
                    let second = merge(b, localB, remoteB)
                else { return nil }
                // The same ratio can come back one representable value away after a JSON round trip.
                let unchanged = original.nextDown...original.nextUp
                let takeLocal = unchanged.contains(remote) && !unchanged.contains(local)
                return .split(axis: axis, ratio: takeLocal ? local : remote, a: first, b: second)
            default: return nil
            }
        }
        return merge(base, mine, stored)
    }

    private static func mergedFloats(
        base: [LayoutDocument.Float], mine: [LayoutDocument.Float], stored: [LayoutDocument.Float]
    ) -> [LayoutDocument.Float] {
        let before = byID(base.map(\.pane))
        let here = byID(mine.map(\.pane))
        let there = byID(stored.map(\.pane))
        let kept = identified(stored.map(\.pane)).compactMap { id, terminal -> Terminal? in
            guard let mine = here[id] else { return before[id] == nil ? terminal : nil }
            return changed(base: before[id], mine: mine, stored: terminal)
        }
        let added = identified(mine.map(\.pane)).filter { before[$0.id] == nil && there[$0.id] == nil }
        return (kept + added.map(\.terminal)).map { LayoutDocument.Float(pane: $0) }
    }

    // The main pane is stored by its place in the tree, which a pane added or closed before it moves.
    private static func mergedRecipe(base: Tab?, mine: Tab, stored: Tab, in panes: Pane) -> LayoutDocument.Recipe? {
        let tab = changed(base: base?.recipe?.tab, mine: mine.recipe?.tab, stored: stored.recipe?.tab)
        let main = changed(base: base.flatMap(mainPane), mine: mainPane(of: mine), stored: mainPane(of: stored))
        return tab.map { LayoutDocument.Recipe(tab: $0, mainPane: main.flatMap { index(of: $0, in: panes) }) }
    }

    private static func mainPane(of tab: Tab) -> PaneIdentity? {
        let ids = identified(tab.panes.terminals).map(\.id)
        return tab.recipe?.mainPane.flatMap { ids.indices.contains($0) ? ids[$0] : nil }
    }

    private static func index(of id: PaneIdentity, in panes: Pane) -> Int? {
        identified(panes.terminals).firstIndex { $0.id == id }
    }

    // Beside the pane it split in `mine`, or the nearest one to it there that is still open.
    private static func inserting(_ terminal: Terminal, _ id: PaneIdentity, into panes: Pane, asIn mine: Pane) -> Pane {
        let open = Set(identified(panes.terminals).map(\.id))
        var ids = identified(mine.terminals).map(\.id)[...]
        var place: (axis: LayoutDocument.Axis, ratio: Double, isFirst: Bool, beside: Set<PaneIdentity>)?
        func find(_ pane: Pane) -> Set<PaneIdentity> {
            guard case .split(let axis, let ratio, let a, let b) = pane else { return [ids.removeFirst()] }
            let first = find(a)
            let second = find(b)
            let isFirst = first.contains(id)
            let beside = (isFirst ? second : first).intersection(open)
            if place == nil, isFirst || second.contains(id), !beside.isEmpty { place = (axis, ratio, isFirst, beside) }
            return first.union(second)
        }
        _ = find(mine)
        let (axis, ratio, isFirst, beside) = place ?? (.vertical, 0.5, false, open)
        var remaining = identified(panes.terminals).map(\.id)[...]
        func insert(_ pane: Pane) -> Pane {
            let count = pane.terminals.count
            let within = Set(remaining.prefix(count))
            guard beside.isSubset(of: within) else {
                remaining = remaining.dropFirst(count)
                return pane
            }
            if case .split(let axis, let ratio, let a, let b) = pane {
                let first = Set(remaining.prefix(a.terminals.count))
                if beside.isSubset(of: first) { return .split(axis: axis, ratio: ratio, a: insert(a), b: b) }
                if beside.isDisjoint(with: first) {
                    return .split(axis: axis, ratio: ratio, a: insert(a), b: insert(b))
                }
            }
            let added = Pane.leaf(terminal)
            return .split(axis: axis, ratio: ratio, a: isFirst ? added : pane, b: isFirst ? pane : added)
        }
        return insert(panes)
    }

    private static func keeping(
        _ panes: Pane, where keeps: (PaneIdentity) -> Bool,
        mapping: (PaneIdentity, Terminal) -> Terminal = { $1 }
    ) -> Pane? {
        var ids = identified(panes.terminals).map(\.id)[...]
        func kept(_ pane: Pane) -> Pane? {
            switch pane {
            case .leaf(let terminal):
                let id = ids.removeFirst()
                return keeps(id) ? .leaf(mapping(id, terminal)) : nil
            case .split(let axis, let ratio, let a, let b):
                let a = kept(a)
                let b = kept(b)
                guard let a, let b else { return a ?? b }
                return .split(axis: axis, ratio: ratio, a: a, b: b)
            }
        }
        return kept(panes)
    }

    private static func identified(_ terminals: [Terminal]) -> [Identified] {
        var unserved: [String?: Int] = [:]
        return terminals.map { terminal in
            if let address = terminal.terminal { return (.terminal(address), terminal) }
            if let token = terminal.page?.token { return (.page(token), terminal) }
            let index = unserved[terminal.cwd, default: 0]
            unserved[terminal.cwd] = index + 1
            return (.unserved(cwd: terminal.cwd, index: index), terminal)
        }
    }

    private static func byID(_ terminals: [Terminal]) -> [PaneIdentity: Terminal] {
        Dictionary(identified(terminals).map { ($0.id, $0.terminal) }) { first, _ in first }
    }

    private static func served(_ terminals: [Terminal]) -> Set<PaneIdentity> {
        Set(identified(terminals).map(\.id).filter(\.isServed))
    }

    private static func same(_ one: Pane, _ other: Pane) -> Bool {
        one.mapTerminals(\.withoutPageSessionState) == other.mapTerminals(\.withoutPageSessionState)
    }

    private static func changed(base: Terminal?, mine: Terminal, stored: Terminal) -> Terminal {
        base?.withoutPageSessionState == mine.withoutPageSessionState ? stored : mine
    }

    private static func changed(base: Terminal?, mine: Terminal?, stored: Terminal?) -> Terminal? {
        base?.withoutPageSessionState == mine?.withoutPageSessionState ? stored : mine
    }

    private static func changed<Value: Equatable>(base: Value, mine: Value, stored: Value) -> Value {
        base == mine ? stored : mine
    }
}
