import ControlProtocol
import Foundation

extension LayoutDocument {
    /// The name `title` gives a tab or workspace: on one line and trimmed, nil when nothing is left, which clears the name.
    public static func givenName(_ title: String) -> String? {
        let trimmed = DisplayName.singleLine(title).trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// The document with tab `key` named `givenName(title)`, an empty title clearing its name. Nil when no workspace holds it.
    public func renamingTab(_ key: UUID, to title: String) -> LayoutDocument? {
        guard workspaces.contains(where: { $0.tabs.contains { $0.key == key } }) else { return nil }
        return LayoutDocument(
            workspaces: workspaces.map { workspace in
                var workspace = workspace
                workspace.tabs = workspace.tabs.map { tab in
                    var tab = tab
                    if tab.key == key { tab.name = Self.givenName(title) }
                    return tab
                }
                return workspace
            },
            core: core)
    }

    /// The document with workspace `key` named `givenName(title)`, an empty title clearing its name. Nil when it holds no
    /// such workspace.
    public func renamingWorkspace(_ key: UUID, to title: String) -> LayoutDocument? {
        guard workspaces.contains(where: { $0.key == key }) else { return nil }
        return LayoutDocument(
            workspaces: workspaces.map { workspace in
                var workspace = workspace
                if workspace.key == key { workspace.pinnedName = Self.givenName(title) }
                return workspace
            },
            core: core)
    }
}
