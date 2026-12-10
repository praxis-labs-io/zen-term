import Foundation

extension LayoutDocument {
    /// The document with tab `key` named `title`, an empty title clearing its name. Nil when no workspace holds it.
    public func renamingTab(_ key: UUID, to title: String) -> LayoutDocument? {
        guard workspaces.contains(where: { $0.tabs.contains { $0.key == key } }) else { return nil }
        return LayoutDocument(
            workspaces: workspaces.map { workspace in
                var workspace = workspace
                workspace.tabs = workspace.tabs.map { tab in
                    var tab = tab
                    if tab.key == key { tab.name = title.isEmpty ? nil : title }
                    return tab
                }
                return workspace
            },
            core: core)
    }

    /// The document with workspace `key` named `title` trimmed, an empty title clearing its name. Nil when it holds no
    /// such workspace.
    public func renamingWorkspace(_ key: UUID, to title: String) -> LayoutDocument? {
        guard workspaces.contains(where: { $0.key == key }) else { return nil }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return LayoutDocument(
            workspaces: workspaces.map { workspace in
                var workspace = workspace
                if workspace.key == key { workspace.pinnedName = trimmed.isEmpty ? nil : trimmed }
                return workspace
            },
            core: core)
    }
}
