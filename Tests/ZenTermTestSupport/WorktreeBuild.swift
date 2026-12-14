import Foundation

package func makeWorktreeBuild(in worktree: URL) throws -> URL {
    let build = worktree.appendingPathComponent(".build/arm64-apple-macosx/debug/ZenTerm")
    try FileManager.default.createDirectory(at: build.deletingLastPathComponent(), withIntermediateDirectories: true)
    FileManager.default.createFile(atPath: build.path, contents: Data(), attributes: [.posixPermissions: 0o755])
    return build
}
