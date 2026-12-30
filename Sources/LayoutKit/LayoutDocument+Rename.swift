import Foundation

import ZenTermCore

extension LayoutDocument {
    /// The name `title` gives a tab or workspace: on one line and trimmed, nil when nothing is left, which clears the name.
    public static func givenName(_ title: String) -> String? {
        layoutGivenName(title: title)
    }

    /// The document with tab `key` named `givenName(title)`, an empty title clearing its name. Nil when no workspace holds it.
    public func renamingTab(_ key: UUID, to title: String) -> LayoutDocument? {
        coreOptionalTransform { try layoutRenamingTab(json: $0, tabKey: key.uuidString, title: title) }
    }

    /// The document with workspace `key` named `givenName(title)`, an empty title clearing its name. Nil when it holds no
    /// such workspace.
    public func renamingWorkspace(_ key: UUID, to title: String) -> LayoutDocument? {
        coreOptionalTransform {
            try layoutRenamingWorkspace(json: $0, workspaceKey: key.uuidString, title: title)
        }
    }
}
