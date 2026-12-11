import Foundation
import WorktreeKit

@testable import ZenTerm

extension GitRepo.Probe {
    // A repo rooted at the folder, for a test that stands in for git with no git behind it.
    static func root(_ folder: URL?) -> Self {
        guard let folder else { return .notARepo }
        return .repo(GitRepo.Facts(root: folder, branch: nil, head: folder.appendingPathComponent(".git/HEAD")))
    }

    static func onThisMac(_ folder: URL?) -> Self {
        folder.map { GitRepo.probe(at: $0, on: .thisMac) } ?? .notARepo
    }
}
