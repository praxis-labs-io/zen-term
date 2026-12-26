import Foundation
import WorktreeKit

nonisolated enum WorkspacePersistence {
    static func save(
        _ workspace: Workspace, replacing originalTitle: String?, completion: @escaping (String?) -> Void
    ) {
        ConfigLoader.write { root in
            if let originalTitle {
                try WorkspacesWriter.update(workspace, originalTitle: originalTitle, configRoot: root)
            } else {
                try WorkspacesWriter.append(workspace, configRoot: root)
            }
        } completion: { result in
            if case .failure(let error) = result {
                completion("Couldn't write the workspaces file: \(error.localizedDescription)")
            } else {
                completion(nil)
            }
        }
    }

    static func delete(_ workspace: Workspace, completion: @escaping (String?) -> Void) {
        ConfigLoader.write {
            try WorkspacesWriter.remove(title: workspace.title, configRoot: $0)
        } completion: { result in
            if case .failure(let error) = result {
                completion("Couldn't write the workspaces file: \(error.localizedDescription)")
            } else {
                completion(nil)
            }
        }
    }
}
