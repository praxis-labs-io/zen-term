import TabKit

struct FamilyStakes: Equatable {
    struct Tab: Hashable {
        let window: Int
        let tab: TabID
    }

    struct Pane: Equatable {
        let window: Int
        let tab: TabID
        let token: Int
        let location: PaneHandle.Location
        let record: PaneRecord
        let isBusy: Bool
        let isVisible: Bool

        var key: Tab { Tab(window: window, tab: tab) }
    }

    struct Window: Equatable {
        let id: Int
        let tabs: [TabID]
    }

    let runningTokens: [Int]
    let cascadedTokens: [Int]
    let cascadedTabs: [Tab]
    let closesOwnerWindow: Bool
    let otherEmptiedWindows: [Int]

    static func compute(
        windows: [Window], owner: Int, panes: [Pane], closingTabs: Set<Tab>, closingPanes: Set<Int>,
        sparingWorkOf spared: Int? = nil
    ) -> FamilyStakes {
        let initialClosing = closingPanes.union(panes.filter { closingTabs.contains($0.key) }.map(\.token))
        var closing = initialClosing
        var lineage: Set<Int> = spared.map { [$0] } ?? []
        var cascadedTabs: [Tab] = []
        let allTabs = windows.flatMap { window in window.tabs.map { Tab(window: window.id, tab: $0) } }

        func tabCloses(_ key: Tab) -> Bool {
            if closingTabs.contains(key) { return true }
            let tree = panes.filter { $0.key == key && $0.location == .tree }
            return !tree.isEmpty && tree.allSatisfy { closing.contains($0.token) }
        }

        var grew = true
        while grew {
            grew = false
            for entry in panes where !closing.contains(entry.token) && entry.record.closes(with: closing) {
                closing.insert(entry.token)
                grew = true
            }
            for key in allTabs where !closingTabs.contains(key) && !cascadedTabs.contains(key) && tabCloses(key) {
                cascadedTabs.append(key)
                for owned in panes where owned.key == key && owned.location != .tree && !closing.contains(owned.token) {
                    closing.insert(owned.token)
                }
                grew = true
            }
            for entry in panes
            where closing.contains(entry.token) && !lineage.contains(entry.token) && entry.record.closes(with: lineage)
            {
                lineage.insert(entry.token)
                grew = true
            }
        }

        let added = panes.filter { closing.contains($0.token) && !initialClosing.contains($0.token) }
        guard !added.isEmpty || !cascadedTabs.isEmpty else {
            return FamilyStakes(
                runningTokens: [], cascadedTokens: [], cascadedTabs: [], closesOwnerWindow: false,
                otherEmptiedWindows: [])
        }

        func empties(_ window: Window) -> Bool {
            !window.tabs.isEmpty && window.tabs.allSatisfy { tabCloses(Tab(window: window.id, tab: $0)) }
        }

        let running = added.filter { $0.isBusy && (spared == nil || !lineage.contains($0.token)) }.map(\.token)
        let cascaded = added.filter { $0.record.closes(with: closing) && $0.isVisible && !$0.isBusy }.map(\.token)
        let closesOwner = windows.first { $0.id == owner }.map(empties) ?? false
        let otherEmptied = windows.filter { $0.id != owner && empties($0) }.map(\.id)

        return FamilyStakes(
            runningTokens: running, cascadedTokens: cascaded, cascadedTabs: cascadedTabs,
            closesOwnerWindow: closesOwner, otherEmptiedWindows: otherEmptied)
    }
}
