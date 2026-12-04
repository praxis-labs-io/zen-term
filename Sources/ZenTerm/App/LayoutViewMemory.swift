import AppKit
import AppLog

// What each window showed of the layout document, kept on this Mac for the next launch's restore.
final class LayoutViewMemory {
    static let key = "LastLayoutView"

    struct Window: Codable, Equatable {
        let frame: CGRect?
        let sidebarDocked: Bool
        let activeWorkspace: UUID?
        let workspaces: [Workspace]
    }

    // Tabs and panes by position: the document gives them no identity of their own.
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

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var windows: [Window] {
        guard let data = defaults.data(forKey: Self.key) else { return [] }
        do {
            return try JSONDecoder().decode([Window].self, from: data)
        } catch {
            Log.warning("layout view state is unreadable: \(error)", category: .workspace)
            return []
        }
    }

    func remember(_ windows: [Window]) {
        guard let data = try? JSONEncoder().encode(windows) else { return }
        defaults.set(data, forKey: Self.key)
    }
}
