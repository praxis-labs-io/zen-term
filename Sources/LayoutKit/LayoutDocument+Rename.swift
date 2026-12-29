import Foundation

#if canImport(ZenTermCore)
    import ZenTermCore
#else
    import ControlProtocol
#endif

extension LayoutDocument {
    /// The name `title` gives a tab or workspace: on one line and trimmed, nil when nothing is left, which clears the name.
    public static func givenName(_ title: String) -> String? {
        #if canImport(ZenTermCore)
            return layoutGivenName(title: title)
        #else
            let trimmed = DisplayName.singleLine(title).trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        #endif
    }

    /// The document with tab `key` named `givenName(title)`, an empty title clearing its name. Nil when no workspace holds it.
    public func renamingTab(_ key: UUID, to title: String) -> LayoutDocument? {
        #if canImport(ZenTermCore)
            return coreOptionalTransform { try layoutRenamingTab(json: $0, tabKey: key.uuidString, title: title) }
        #else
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
        #endif
    }

    /// The document with workspace `key` named `givenName(title)`, an empty title clearing its name. Nil when it holds no
    /// such workspace.
    public func renamingWorkspace(_ key: UUID, to title: String) -> LayoutDocument? {
        #if canImport(ZenTermCore)
            return coreOptionalTransform {
                try layoutRenamingWorkspace(json: $0, workspaceKey: key.uuidString, title: title)
            }
        #else
            guard workspaces.contains(where: { $0.key == key }) else { return nil }
            return LayoutDocument(
                workspaces: workspaces.map { workspace in
                    var workspace = workspace
                    if workspace.key == key { workspace.pinnedName = Self.givenName(title) }
                    return workspace
                },
                core: core)
        #endif
    }
}
