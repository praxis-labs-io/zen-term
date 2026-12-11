import Foundation
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct GitRepoInsideTests {
    private let root = URL(fileURLWithPath: "/tmp/zt-repos/feature-x", isDirectory: true)

    @Test func theFolderItselfAndAnythingBelowItAreInside() {
        #expect(GitRepo.isInside(root, root))
        #expect(GitRepo.isInside(root.appendingPathComponent("src/app", isDirectory: true), root))
    }

    @Test func anUnstandardizedPathIsInsideTheFolderItNames() {
        let noisy = root.deletingLastPathComponent().appendingPathComponent(".").appendingPathComponent("feature-x")
        #expect(GitRepo.isInside(noisy, root))
        #expect(GitRepo.isInside(root, noisy))
    }

    @Test func aSiblingSharingAPathPrefixIsNotInside() {
        let sibling = root.deletingLastPathComponent().appendingPathComponent("feature-x-old", isDirectory: true)
        #expect(!GitRepo.isInside(sibling, root))
        #expect(!GitRepo.isInside(nil, root))
    }
}
