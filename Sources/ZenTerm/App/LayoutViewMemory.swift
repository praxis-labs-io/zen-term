import AppKit
import AppLog
import LayoutKit
import WorktreeKit

// What each window showed of the layout document, kept on this Mac for the next launch's restore.
final class LayoutViewMemory {
    static let key = "LayoutView"
    static let schemaOneKey = "LastLayoutView"

    nonisolated struct Window: Codable, Equatable {
        let frame: CGRect?
        let sidebarDocked: Bool
        var machineScope: SidebarMachineScope?
        let activeWorkspace: UUID?
        let workspaces: [Workspace]
    }

    // Tabs by key and the focused pane by terminal address, since another Mac can add or remove either.
    nonisolated struct Workspace: Codable, Equatable {
        let key: UUID
        let activeTab: UUID?
        let tabs: [Tab]
    }

    nonisolated struct Tab: Codable, Equatable {
        let key: UUID
        let focusedPane: String?
        let bottomDrawerOpen: Bool
        let rightDrawerOpen: Bool
    }

    // Schema 1 paired tabs and panes by position, so only the document read beside it can convert it.
    nonisolated enum SchemaOne {
        struct Window: Codable, Equatable {
            let frame: CGRect?
            let sidebarDocked: Bool
            let activeWorkspace: UUID?
            let workspaces: [Workspace]
        }

        struct Workspace: Codable, Equatable {
            let key: UUID
            let activeTab: Int
            let tabs: [Tab]
        }

        struct Tab: Codable, Equatable {
            let focusedPane: Int
            let bottomDrawerOpen: Bool
            let rightDrawerOpen: Bool
        }

        static func converted(_ windows: [Window], in document: LayoutDocument) -> [LayoutViewMemory.Window] {
            let byKey = Dictionary(document.workspaces.map { ($0.key, $0) }) { first, _ in first }
            return windows.map { window in
                LayoutViewMemory.Window(
                    frame: window.frame, sidebarDocked: window.sidebarDocked, activeWorkspace: window.activeWorkspace,
                    workspaces: window.workspaces.compactMap { view in
                        byKey[view.key].map { converted(view, in: $0) }
                    })
            }
        }

        private static func converted(
            _ view: Workspace, in layout: LayoutDocument.Workspace
        ) -> LayoutViewMemory.Workspace {
            LayoutViewMemory.Workspace(
                key: view.key,
                activeTab: layout.tabs.indices.contains(view.activeTab) ? layout.tabs[view.activeTab].key : nil,
                tabs: zip(layout.tabs, view.tabs).map { tab, view in
                    let panes = tab.panes.terminals
                    return LayoutViewMemory.Tab(
                        key: tab.key,
                        focusedPane: panes.indices.contains(view.focusedPane) ? panes[view.focusedPane].terminal : nil,
                        bottomDrawerOpen: view.bottomDrawerOpen, rightDrawerOpen: view.rightDrawerOpen)
                })
        }
    }

    nonisolated enum Saved: Sendable {
        case keyed([Window])
        case byPosition([SchemaOne.Window])

        func windows(in document: LayoutDocument) -> [Window] {
            switch self {
            case .keyed(let windows): return windows
            case .byPosition(let windows): return SchemaOne.converted(windows, in: document)
            }
        }
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    // Only an older app writes schema 1 view state once this one has run, so it is the newer of the two.
    var saved: Saved {
        if let data = defaults.data(forKey: Self.schemaOneKey) { return .byPosition(Self.decoded(data) ?? []) }
        return .keyed(defaults.data(forKey: Self.key).flatMap(Self.decoded) ?? [])
    }

    func remember(_ windows: [Window]) {
        guard let data = try? JSONEncoder().encode(windows) else { return }
        defaults.set(data, forKey: Self.key)
        defaults.removeObject(forKey: Self.schemaOneKey)
    }

    private nonisolated static func decoded<Stored: Decodable>(_ data: Data) -> Stored? {
        do {
            return try JSONDecoder().decode(Stored.self, from: data)
        } catch {
            Log.warning("layout view state is unreadable: \(error)", category: .workspace)
            return nil
        }
    }
}
