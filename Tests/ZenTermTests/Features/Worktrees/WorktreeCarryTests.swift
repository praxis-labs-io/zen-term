import XCTest

@testable import ZenTerm

// WorktreeCarry's decisions on canned git output; WorktreeCarryGitTests runs each command against real git.
final class WorktreeCarryTests: XCTestCase {
    private var runner: FakeRunner!
    private var root: URL!
    private var repo: URL!
    private var worktree: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        runner = FakeRunner.install()
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("worktree-carry-\(UUID().uuidString)", isDirectory: true)
        repo = root.appendingPathComponent("work", isDirectory: true)
        worktree = root.appendingPathComponent("tree", isDirectory: true)
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: worktree, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        MachineCommand.runOverrideForTesting = nil
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    func test_copy_namesEveryEntryAsItStarts() throws {
        try write("SECRET=1\n", to: ".env", in: repo)
        untracked(".env")

        var seen: [String] = []
        let report = WorktreeCarry.copy(
            [".env", "missing"], from: repo, into: worktree, onEntry: { seen.append($0) })

        XCTAssertEqual(seen, [".env", "missing"])
        XCTAssertEqual(report.carried, [".env"])
    }

    func test_copy_bringsAnIgnoredFile() throws {
        try write("SECRET=1\n", to: ".env", in: repo)
        untracked(".env")

        let report = WorktreeCarry.copy([".env"], from: repo, into: worktree)

        XCTAssertEqual(report.carried, [".env"])
        XCTAssertEqual(report.skipped, [])
        XCTAssertEqual(
            try String(contentsOf: worktree.appendingPathComponent(".env"), encoding: .utf8),
            "SECRET=1\n")
    }

    func test_copy_bringsAnIgnoredDirectoryAndItsContents() throws {
        try write("{}\n", to: "node_modules/pkg/package.json", in: repo)
        untracked("node_modules")

        let report = WorktreeCarry.copy(["node_modules"], from: repo, into: worktree)

        XCTAssertEqual(report.carried, ["node_modules"])
        XCTAssertEqual(
            try String(
                contentsOf: worktree.appendingPathComponent("node_modules/pkg/package.json"),
                encoding: .utf8), "{}\n")
    }

    func test_copy_bringsASymlinkAsASymlinkRatherThanItsTarget() throws {
        try write("real\n", to: "node_modules/.store/real.txt", in: repo)
        try FileManager.default.createSymbolicLink(
            atPath: repo.appendingPathComponent("node_modules/link.txt").path,
            withDestinationPath: ".store/real.txt")
        untracked("node_modules")

        XCTAssertEqual(
            WorktreeCarry.copy(["node_modules"], from: repo, into: worktree).carried,
            ["node_modules"])

        let link = worktree.appendingPathComponent("node_modules/link.txt").path
        XCTAssertEqual(
            try FileManager.default.attributesOfItem(atPath: link)[.type] as? FileAttributeType,
            .typeSymbolicLink, "the link itself has to come across, not what it points at")
        XCTAssertEqual(
            try FileManager.default.destinationOfSymbolicLink(atPath: link), ".store/real.txt")
    }

    func test_copy_carriesTheRestWhenOneEntryIsSkipped() throws {
        try write("SECRET=1\n", to: ".env", in: repo)
        untracked(".env")

        let report = WorktreeCarry.copy([".env", "absent", ".env"], from: repo, into: worktree)

        XCTAssertEqual(report.carried, [".env"], "the third repeats the first, which now exists")
        XCTAssertEqual(
            report.skipped,
            [
                CarryReport.Skipped(name: "absent", reason: .notThere),
                CarryReport.Skipped(name: ".env", reason: .alreadyInTheWorktree),
            ])
    }

    func test_copy_marksAnEntryGitCouldNotCheckUnreadable() throws {
        try write("SECRET=1\n", to: ".env", in: repo)

        let report = WorktreeCarry.copy([".env"], from: repo, into: worktree)

        XCTAssertEqual(report.skipped, [CarryReport.Skipped(name: ".env", reason: .unreadable)])
        XCTAssertFalse(GitFixture.exists(worktree.appendingPathComponent(".env")))
    }

    func test_ignoredEntries_listsIgnoredFilesAndCollapsesIgnoredDirectories() throws {
        status("!! .build/", "!! .env")

        XCTAssertEqual(
            WorktreeCarry.ignoredEntries(in: repo, chosen: [])?.resting, [".build", ".env"])
    }

    func test_ignoredEntries_foldsAFolderThatSpraysIgnoredFiles() throws {
        status("!! .env", "!! log/one.log", "!! log/two.log")

        XCTAssertEqual(WorktreeCarry.ignoredEntries(in: repo, chosen: [])?.resting, [".env", "log"])
    }

    func test_copy_ofATrackedFolderWithNothingIgnoredInIt_saysNothingIsThere() throws {
        try write("x\n", to: "src/main.swift", in: repo)
        tracked("src", holding: "src/main.swift")
        status(under: "src")

        let report = WorktreeCarry.copy(["src"], from: repo, into: worktree)

        XCTAssertEqual(report.carried, [])
        XCTAssertEqual(report.skipped, [CarryReport.Skipped(name: "src", reason: .notThere)])
    }

    func test_copy_refusesToWriteThroughASymlinkedParentInTheWorktree() throws {
        let outside = root.appendingPathComponent("outside", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try write("k\n", to: "config/.keep", in: repo)
        try write("S\n", to: "config/a.secret", in: repo)
        try FileManager.default.createSymbolicLink(
            at: worktree.appendingPathComponent("config"), withDestinationURL: outside)
        tracked("config", holding: "config/.keep")
        status("!! config/a.secret", under: "config")

        let report = WorktreeCarry.copy(["config"], from: repo, into: worktree)

        XCTAssertEqual(report.carried, [])
        XCTAssertEqual(
            report.skipped, [CarryReport.Skipped(name: "config", reason: .leavesTheWorkspace)])
        XCTAssertFalse(
            GitFixture.exists(outside.appendingPathComponent("a.secret")),
            "nothing may be written through the link")
    }

    func test_copy_ofAPartlyTrackedFolder_refusesASymlinkPointingOut() throws {
        let bystander = root.appendingPathComponent("bystander.txt")
        try GitFixture.write("untouched\n", to: bystander)
        try write("k\n", to: "config/.keep", in: repo)
        try FileManager.default.createSymbolicLink(
            at: repo.appendingPathComponent("config/out.link"), withDestinationURL: bystander)
        try FileManager.default.createDirectory(
            at: worktree.appendingPathComponent("config"), withIntermediateDirectories: true)
        tracked("config", holding: "config/.keep")
        status("!! config/out.link", under: "config")

        let report = WorktreeCarry.copy(["config"], from: repo, into: worktree)

        XCTAssertEqual(report.carried, [])
        XCTAssertEqual(
            report.skipped, [CarryReport.Skipped(name: "config", reason: .leavesTheWorkspace)])
    }

    func test_ignoredEntries_keepsTheFoldedFilesReachableBehindTheFolder() throws {
        status("!! .env", "!! log/one.log", "!! log/two.log")

        let catalog = try XCTUnwrap(WorktreeCarry.ignoredEntries(in: repo, chosen: []))

        XCTAssertEqual(catalog.resting, [".env", "log"], "at rest the folder stands in for its files")
        XCTAssertEqual(
            catalog.entries, [".env", "log", "log/one.log", "log/two.log"],
            "every file is still a row, sitting under the folder it folded into")
        XCTAssertEqual(catalog.fileCounts, ["log": 2], "so the row can say what it stands for")
    }

    func test_ignoredEntries_doesNotFoldAFolderHoldingSomethingAlreadyChosen() throws {
        status("!! config/credentials/development.key", "!! config/credentials/production.key")

        XCTAssertEqual(
            WorktreeCarry.ignoredEntries(in: repo, chosen: [])?.resting, ["config/credentials"],
            "with nothing chosen there it folds")

        XCTAssertEqual(
            WorktreeCarry.ignoredEntries(
                in: repo, chosen: ["config/credentials/production.key"])?.resting,
            ["config/credentials/development.key", "config/credentials/production.key"],
            "a chosen child expands it, so the pick sits among its siblings")
    }

    func test_ignoredEntries_doesNotFoldAFolderWhoseChildrenAreDirectories() throws {
        status("!! pkg/.turbo/", "!! pkg/node_modules/")

        XCTAssertEqual(
            WorktreeCarry.ignoredEntries(in: repo, chosen: [])?.resting,
            ["pkg/.turbo", "pkg/node_modules"])
    }

    func test_ignoredEntries_doesNotFoldASingleFile() throws {
        status("!! config/master.key")

        XCTAssertEqual(
            WorktreeCarry.ignoredEntries(in: repo, chosen: [])?.resting, ["config/master.key"])
    }

    func test_ignoredEntries_listsANestedIgnoredPathOnItsOwn() throws {
        status("!! config/credentials/development.key")

        XCTAssertEqual(
            WorktreeCarry.ignoredEntries(in: repo, chosen: [])?.resting,
            ["config/credentials/development.key"])
    }

    func test_ignoredEntries_leavesOutWhatGitTracks() throws {
        status(" M tracked.txt", "?? new.txt", "!! .env")

        XCTAssertEqual(WorktreeCarry.ignoredEntries(in: repo, chosen: [])?.resting, [".env"])
    }

    func test_ignoredEntries_isNilWhenTheFolderIsNotARepo() {
        XCTAssertNil(WorktreeCarry.ignoredEntries(in: root, chosen: []))
    }

    func test_copy_bringsANestedEntryUnderAParentTheWorktreeHas() throws {
        try write("key\n", to: "config/credentials/development.key", in: repo)
        try FileManager.default.createDirectory(
            at: worktree.appendingPathComponent("config/credentials"), withIntermediateDirectories: true)
        untracked("config/credentials/development.key")

        let report = WorktreeCarry.copy(
            ["config/credentials/development.key"], from: repo, into: worktree)

        XCTAssertEqual(report.carried, ["config/credentials/development.key"])
        XCTAssertEqual(report.skipped, [])
        XCTAssertEqual(
            try String(
                contentsOf: worktree.appendingPathComponent("config/credentials/development.key"),
                encoding: .utf8),
            "key\n")
    }

    func test_copy_createsTheParentTheWorktreeDoesNotHave() throws {
        try write("{}\n", to: ".claude/settings.local.json", in: repo)
        untracked(".claude/settings.local.json")
        XCTAssertFalse(GitFixture.exists(worktree.appendingPathComponent(".claude")))

        let report = WorktreeCarry.copy(
            [".claude/settings.local.json"], from: repo, into: worktree)

        XCTAssertEqual(report.carried, [".claude/settings.local.json"])
        XCTAssertEqual(report.skipped, [])
        XCTAssertEqual(
            try String(
                contentsOf: worktree.appendingPathComponent(".claude/settings.local.json"),
                encoding: .utf8),
            "{}\n")
    }

    func test_copy_refusesANestedPathGitTracks() throws {
        try write("a: 1\n", to: "config/database.yml", in: repo)
        tracked("config/database.yml", holding: "config/database.yml")

        let report = WorktreeCarry.copy(["config/database.yml"], from: repo, into: worktree)

        XCTAssertEqual(report.carried, [])
        XCTAssertEqual(
            report.skipped,
            [CarryReport.Skipped(name: "config/database.yml", reason: .tracked)])
    }

    func test_copy_refusesANestedEntryThatClimbsOut() throws {
        let bystander = root.appendingPathComponent("bystander.txt")
        try GitFixture.write("untouched\n", to: bystander)

        let report = WorktreeCarry.copy(
            ["config/../../bystander.txt"], from: repo, into: worktree)

        XCTAssertEqual(report.carried, [])
        XCTAssertEqual(
            report.skipped,
            [CarryReport.Skipped(name: "config/../../bystander.txt", reason: .leavesTheWorkspace)])
        XCTAssertEqual(try String(contentsOf: bystander, encoding: .utf8), "untouched\n")
    }

    func test_copy_reportsAnEntryThatIsNotThere() {
        let report = WorktreeCarry.copy(["node_modules"], from: repo, into: worktree)

        XCTAssertEqual(report.carried, [])
        XCTAssertEqual(
            report.skipped, [CarryReport.Skipped(name: "node_modules", reason: .notThere)])
        XCTAssertEqual(try? FileManager.default.contentsOfDirectory(atPath: worktree.path), [])
    }

    func test_copy_refusesATrackedPath() throws {
        try write("edited\n", to: "tracked.txt", in: repo)
        tracked("tracked.txt", holding: "tracked.txt")

        let report = WorktreeCarry.copy(["tracked.txt"], from: repo, into: worktree)

        XCTAssertEqual(report.carried, [])
        XCTAssertEqual(
            report.skipped, [CarryReport.Skipped(name: "tracked.txt", reason: .tracked)])
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: worktree.path), [],
            "the worktree has to still be clean, which is what refusing a tracked path buys")
    }

    func test_copy_refusesAnEntryThatLeavesTheWorkspace() throws {
        let bystander = root.appendingPathComponent("bystander.txt")
        try GitFixture.write("untouched\n", to: bystander)

        let report = WorktreeCarry.copy(["../bystander.txt"], from: repo, into: worktree)

        XCTAssertEqual(report.carried, [])
        XCTAssertEqual(
            report.skipped,
            [CarryReport.Skipped(name: "../bystander.txt", reason: .leavesTheWorkspace)])
        XCTAssertEqual(try String(contentsOf: bystander, encoding: .utf8), "untouched\n")
    }

    func test_copy_leavesADanglingSymlinkTheWorktreeAlreadyHas() throws {
        try write("new\n", to: "node_modules/fresh.txt", in: repo)
        let existing = worktree.appendingPathComponent("node_modules")
        try FileManager.default.createSymbolicLink(
            atPath: existing.path, withDestinationPath: "../gone")
        untracked("node_modules")

        let report = WorktreeCarry.copy(["node_modules"], from: repo, into: worktree)

        XCTAssertEqual(report.carried, [])
        XCTAssertEqual(
            report.skipped,
            [CarryReport.Skipped(name: "node_modules", reason: .alreadyInTheWorktree)])
        XCTAssertEqual(
            try FileManager.default.destinationOfSymbolicLink(atPath: existing.path), "../gone")
    }

    func test_copy_refusesASymlinkPointingOutsideTheWorkspace() throws {
        let outside = root.appendingPathComponent("shared", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try GitFixture.write("secret\n", to: outside.appendingPathComponent(".env"))
        try FileManager.default.createSymbolicLink(
            atPath: repo.appendingPathComponent(".env").path, withDestinationPath: "../shared/.env")
        untracked(".env")

        let report = WorktreeCarry.copy([".env"], from: repo, into: worktree)

        XCTAssertEqual(report.carried, [])
        XCTAssertEqual(
            report.skipped, [CarryReport.Skipped(name: ".env", reason: .leavesTheWorkspace)])
        XCTAssertFalse(GitFixture.exists(worktree.appendingPathComponent(".env")))
    }

    func test_copy_refusesAnEntryTheWorktreeAlreadyHas() throws {
        try write("new\n", to: "node_modules/fresh.txt", in: repo)
        let existing = worktree.appendingPathComponent("node_modules", isDirectory: true)
        try write("old\n", to: "node_modules/stale.txt", in: worktree)
        untracked("node_modules")

        let report = WorktreeCarry.copy(["node_modules"], from: repo, into: worktree)

        XCTAssertEqual(report.carried, [])
        XCTAssertEqual(
            report.skipped,
            [CarryReport.Skipped(name: "node_modules", reason: .alreadyInTheWorktree)])
        XCTAssertFalse(GitFixture.exists(existing.appendingPathComponent("fresh.txt")))
        XCTAssertTrue(GitFixture.exists(existing.appendingPathComponent("stale.txt")))
    }

    func test_copy_removesAPartialEntryWhenTheCopyFails() throws {
        try write("readable\n", to: "node_modules/pkg/fine.txt", in: repo)
        let locked = repo.appendingPathComponent("node_modules/pkg/locked.txt")
        try GitFixture.write("locked\n", to: locked)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        addTeardownBlock {
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o644], ofItemAtPath: locked.path)
        }
        untracked("node_modules")

        let report = WorktreeCarry.copy(["node_modules"], from: repo, into: worktree)

        XCTAssertEqual(report.carried, [])
        XCTAssertEqual(report.skipped.count, 1)
        XCTAssertEqual(report.skipped.first?.name, "node_modules")
        if case .copyFailed = report.skipped.first?.reason {
        } else {
            XCTFail("expected a copyFailed reason, got \(String(describing: report.skipped.first))")
        }
        XCTAssertFalse(
            GitFixture.exists(worktree.appendingPathComponent("node_modules")),
            "a half-copied entry has to be taken back, not left for a package manager to find")
    }

    private func write(_ contents: String, to relative: String, in base: URL) throws {
        let url = base.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try GitFixture.write(contents, to: url)
    }

    private func lsFiles(_ name: String) -> [String] {
        ["git", "--literal-pathspecs", "ls-files", "-z", "--", name]
    }

    private func untracked(_ name: String) {
        runner.reply(lsFiles(name))
    }

    private func tracked(_ name: String, holding files: String...) {
        runner.reply(lsFiles(name), files.map { $0 + "\0" }.joined())
    }

    private func status(_ lines: String..., under path: String? = nil) {
        runner.reply(["git", "rev-parse", "--show-prefix"])
        let pathspec = path.map { ["--", $0] } ?? []
        runner.reply(
            ["git", "--literal-pathspecs", "status", "--porcelain", "--ignored", "-z"] + pathspec,
            lines.map { $0 + "\0" }.joined())
    }
}
