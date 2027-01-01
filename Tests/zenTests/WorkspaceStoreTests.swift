import Foundation
import Testing
import ZenTermTestSupport

@testable import WorktreeKit

// Which folder of `~/.zenterm/workspaces` keeps a workspace's pages, in a home of the test's own.
@Suite(.leakChecked)
final class WorkspaceStoreTests {
    private let root: URL
    private let home: URL
    private let files = FileManager.default

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("zen-workspace-store-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        home = root.appendingPathComponent("home", isDirectory: true)
        try files.createDirectory(at: home, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    private var namespace: URL { home.appendingPathComponent(".zenterm/workspaces", isDirectory: true) }

    private func repo(_ path: String) throws -> URL {
        let repo = root.appendingPathComponent(path, isDirectory: true)
        try files.createDirectory(at: repo, withIntermediateDirectories: true)
        return repo
    }

    private func store(_ owner: URL) -> WorkspaceStore { WorkspaceStore(owner: owner, home: home) }

    private func keep(_ page: String, in pages: URL) throws {
        let folder = pages.appendingPathComponent(page)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("<title>\(page)</title>".utf8).write(to: folder.appendingPathComponent("index.html"))
    }

    private func record(_ text: String, in folder: String) throws -> URL {
        let folder = namespace.appendingPathComponent(folder)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("workspace.json")
        try Data(text.utf8).write(to: file)
        return file
    }

    private func mode(_ url: URL) throws -> Int? {
        try files.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
    }

    @Test func aWorkspaceTakesItsPlainNameAndRecordsItselfInPrivateFolders() throws {
        let app = try repo("dev/My App")

        let pages = try store(app).claimPagesFolder()

        let folder = namespace.appendingPathComponent("my-app")
        #expect(pages.path == folder.appendingPathComponent("pages").path)
        let file = folder.appendingPathComponent("workspace.json")
        let record = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
        #expect(record?["folder"] as? String == app.path)
        #expect(record?["version"] as? Int == 1)
        for made in [home.appendingPathComponent(".zenterm"), namespace, folder, pages] {
            #expect(try mode(made) == 0o700, "\(made.path)")
        }
        #expect(try mode(file) == 0o600)
    }

    @Test func aLookupAnswersNoPagesAndCreatesNothing() throws {
        #expect(try store(try repo("dev/app")).pages() == [])

        #expect(try files.contentsOfDirectory(atPath: home.path) == [])
    }

    @Test func twoReposOfOneNameKeepTheirPagesApart_andEachFindsItsOwnAgain() throws {
        let first = try repo("one/app")
        let second = try repo("two/app")

        let firstPages = try store(first).claimPagesFolder()
        let secondPages = try store(second).claimPagesFolder()
        try keep("release", in: firstPages)
        try keep("launch", in: secondPages)

        #expect(firstPages.path == namespace.appendingPathComponent("app/pages").path)
        #expect(
            secondPages.path
                == namespace.appendingPathComponent("\(WorktreeStore.directoryName(for: second))/pages").path)
        #expect(try store(first).claimPagesFolder() == firstPages)
        #expect(try store(second).claimPagesFolder() == secondPages)
        #expect(try store(first).pages().map(\.name) == ["release"])
        #expect(try store(second).pages().map(\.name) == ["launch"])
    }

    @Test func reposOfOneNameThatClaimAtTheSameMomentEachGetTheirOwnFolder() throws {
        let owners = try (0..<24).map { try repo("\($0)/app") }
        let home = home

        DispatchQueue.concurrentPerform(iterations: owners.count) { index in
            _ = try? WorkspaceStore(owner: owners[index], home: home).claimPagesFolder()
        }

        #expect(Set(try owners.map { try store($0).claimPagesFolder() }).count == owners.count)
    }

    @Test func aFolderMadeByHandIsReadByAnyRepoOfItsName_andBelongsToTheFirstThatKeepsAPage() throws {
        let pages = namespace.appendingPathComponent("app/pages")
        try keep("plan", in: pages)
        let first = try repo("one/app")
        let second = try repo("two/app")

        #expect(try store(second).pages().map(\.name) == ["plan"])
        #expect(try store(first).claimPagesFolder().path == pages.path)

        #expect(try store(first).pages().map(\.name) == ["plan"])
        #expect(try store(second).pages() == [])
    }

    @Test func theNextRepoOfTheNameTakesOverOnceTheRecordedOneIsGone() throws {
        _ = try record(#"{"folder": "\#(root.path)/one/app", "version": 1}"#, in: "app")

        #expect(
            try store(try repo("two/app")).claimPagesFolder().path == namespace.appendingPathComponent("app/pages").path
        )
    }

    @Test(arguments: ["/Volumes/zen-test-no-such-disk/app", "empty-mount/app", "locked/app"])
    func aRecordedRepoThatMayOnlyBeOutOfReachKeepsItsFolder(_ away: String) throws {
        _ = try repo("empty-mount")
        let locked = try repo("locked")
        try files.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        defer { try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path) }
        let next = try repo("two/app")
        let recorded = away.hasPrefix("/") ? away : "\(root.path)/\(away)"
        _ = try record(#"{"folder": "\#(recorded)", "version": 1}"#, in: "app")

        #expect(
            try store(next).claimPagesFolder().path
                == namespace.appendingPathComponent("\(WorktreeStore.directoryName(for: next))/pages").path)
    }

    @Test func aRepoThatTookASuffixKeepsItOnceThePlainNameIsFree() throws {
        let first = try repo("one/app")
        let second = try repo("two/app")
        _ = try store(first).claimPagesFolder()
        let pages = try store(second).claimPagesFolder()

        try files.removeItem(at: first)

        #expect(try store(second).claimPagesFolder() == pages)
    }

    @Test(arguments: [
        (#"{"version": 2, "workspace": "4f1c"}"#, true),
        (#"{"version": 1}"#, false),
        (#"{"folder": "dev/app", "version": 1}"#, false),
        ("", false),
    ])
    func aRecordThisZenCannotReadIsLeftAlone(_ text: String, isNewer: Bool) throws {
        let file = try record(text, in: "app")
        let app = store(try repo("dev/app"))

        let expected: WorkspaceStore.StoreError = isNewer ? .newerRecord(file.path) : .unreadableRecord(file.path)
        #expect(throws: expected) { try app.claimPagesFolder() }
        #expect(throws: expected) { try app.pages() }
        #expect(try String(contentsOf: file, encoding: .utf8) == text)
    }

    @Test(arguments: [".zenterm/workspaces", ".zenterm/workspaces/app", ".zenterm/workspaces/app/pages"])
    func aLinkBelowTheStoreIsRefused_andNothingIsWrittenThroughIt(_ linked: String) throws {
        let elsewhere = try repo("elsewhere")
        let link = home.appendingPathComponent(linked)
        try files.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try files.createSymbolicLink(at: link, withDestinationURL: elsewhere)
        let app = store(try repo("dev/app"))

        #expect(throws: WorkspaceStore.StoreError.blocked(link.path)) { try app.claimPagesFolder() }
        #expect(throws: WorkspaceStore.StoreError.blocked(link.path)) { try app.pages() }
        #expect(try files.contentsOfDirectory(atPath: elsewhere.path) == [])
    }

    @Test func theStoreItselfMayBeALink() throws {
        let volume = try repo("volume")
        try files.createSymbolicLink(at: home.appendingPathComponent(".zenterm"), withDestinationURL: volume)
        let app = store(try repo("dev/app"))

        try keep("release", in: try app.claimPagesFolder())

        #expect(try app.pages().map(\.name) == ["release"])
        #expect(files.fileExists(atPath: volume.appendingPathComponent("workspaces/app/workspace.json").path))
    }

    @Test func theListHoldsOnlyPageFolders_withThePageToOpenOrTheFolderWithoutOne() throws {
        let app = store(try repo("dev/app"))
        let pages = try app.claimPagesFolder()
        try keep("release", in: pages)
        try keep(".staged", in: pages)
        try files.createDirectory(at: pages.appendingPathComponent("notes"), withIntermediateDirectories: true)
        try Data().write(to: pages.appendingPathComponent("loose.html"))
        try files.createSymbolicLink(at: pages.appendingPathComponent("linked"), withDestinationURL: root)

        #expect(
            try app.pages() == [
                WorkspaceStore.Page(name: "notes", path: pages.appendingPathComponent("notes").path),
                WorkspaceStore.Page(name: "release", path: pages.appendingPathComponent("release/index.html").path),
            ])
    }
}
