import Foundation
import WorktreeKit

enum OnboardingFolderOpen {
    static func apply<Landing>(
        _ folders: [URL], existing: Set<URL>, configured: [Workspace],
        reuse: (OnboardingWorkspaceList.Address) -> Landing?,
        create: (URL, Workspace?) -> Landing
    ) -> (landings: [Landing], missing: [URL]) {
        var landings: [Landing] = []
        var missing: [URL] = []
        for folder in folders {
            guard existing.contains(folder) else {
                missing.append(folder)
                continue
            }
            let address = OnboardingWorkspaceList.Address(folder)
            if let found = reuse(address) {
                landings.append(found)
            } else {
                let entry = configured.first { OnboardingWorkspaceList.Address($0.path) == address }
                landings.append(create(folder, entry))
            }
        }
        return (landings, missing)
    }
}
