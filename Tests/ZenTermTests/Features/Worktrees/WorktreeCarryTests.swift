import WorktreeKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

// WorktreeCarry's decisions on canned git and file facts; WorktreeCarryGitTests runs git and the script for real.
nonisolated final class WorktreeCarryTests: XCTestCase {
    private var runner: FakeRunner!
    private var files: FakeCarryFiles!
    private let root = URL(fileURLWithPath: "/carry", isDirectory: true)
    private let repo = URL(fileURLWithPath: "/carry/work", isDirectory: true)
    private let worktree = URL(fileURLWithPath: "/carry/tree", isDirectory: true)

    override func setUp() {
        super.setUp()
        runner = FakeRunner.install()
        files = FakeCarryFiles.install(on: runner)
        files.directory(root)
        files.directory(repo)
        files.directory(worktree)
    }

    override func tearDown() {
        MachineCommand.runOverrideForTesting = nil
        super.tearDown()
    }

    @concurrent
    func test_copy_namesEveryEntryAsItStarts() async {
        files.file(source(".env"))
        untracked(".env")

        var seen: [String] = []
        let report = WorktreeCarry.copy(
            [".env", "missing"], from: repo, into: worktree, on: .thisMac, onEntry: { seen.append($0) })

        XCTAssertEqual(seen, [".env", "missing"])
        XCTAssertEqual(report.carried, [".env"])
    }

    @concurrent
    func test_copy_bringsAnIgnoredFile() async {
        files.file(source(".env"))
        untracked(".env")

        let report = WorktreeCarry.copy([".env"], from: repo, into: worktree, on: .thisMac)

        XCTAssertEqual(report.carried, [".env"])
        XCTAssertEqual(report.skipped, [])
        XCTAssertEqual(files.copies, [[copy(".env")]])
    }

    @concurrent
    func test_copy_bringsAnIgnoredDirectory() async {
        files.directory(source("node_modules"))
        untracked("node_modules")

        let report = WorktreeCarry.copy(["node_modules"], from: repo, into: worktree, on: .thisMac)

        XCTAssertEqual(report.carried, ["node_modules"])
        XCTAssertEqual(files.copies, [[copy("node_modules")]])
    }

    @concurrent
    func test_copy_runsOnTheWorktreesMachine() async {
        let air = Machine.remote("air")
        files.file(source(".env"))
        untracked(".env")

        XCTAssertEqual(WorktreeCarry.copy([".env"], from: repo, into: worktree, on: air).carried, [".env"])
        XCTAssertEqual(Set(runner.ran.map(\.machine)), [air], "git, the facts and the copy all run there")
    }

    @concurrent
    func test_copy_carriesTheRestWhenOneEntryIsSkipped() async {
        files.file(source(".env"))
        untracked(".env")

        let report = WorktreeCarry.copy([".env", "absent", ".env"], from: repo, into: worktree, on: .thisMac)

        XCTAssertEqual(report.carried, [".env"], "the third repeats the first, which now exists")
        XCTAssertEqual(
            report.skipped,
            [
                CarryReport.Skipped(name: "absent", reason: .notThere),
                CarryReport.Skipped(name: ".env", reason: .alreadyInTheWorktree),
            ])
        XCTAssertEqual(files.copies, [[copy(".env")]])
    }

    @concurrent
    func test_copy_refusesAnEntryUnderOneThisCarryAlreadyWrote() async {
        files.directory(source("config"))
        files.file(source("config/master.key"))
        untracked("config")
        untracked("config/master.key")

        let report = WorktreeCarry.copy(["config", "config/master.key"], from: repo, into: worktree, on: .thisMac)

        XCTAssertEqual(report.carried, ["config"])
        XCTAssertEqual(
            report.skipped, [CarryReport.Skipped(name: "config/master.key", reason: .alreadyInTheWorktree)])
    }

    @concurrent
    func test_copy_marksAnEntryGitCouldNotCheckUnreadable() async {
        files.file(source(".env"))

        let report = WorktreeCarry.copy([".env"], from: repo, into: worktree, on: .thisMac)

        XCTAssertEqual(report.skipped, [CarryReport.Skipped(name: ".env", reason: .unreadable)])
        XCTAssertEqual(files.copies, [])
    }

    @concurrent
    func test_copy_ofATrackedFolderWithNothingIgnoredInIt_saysNothingIsThere() async {
        files.directory(source("src"))
        files.file(source("src/main.swift"))
        tracked("src", holding: "src/main.swift")
        status(under: "src")

        let report = WorktreeCarry.copy(["src"], from: repo, into: worktree, on: .thisMac)

        XCTAssertEqual(report.carried, [])
        XCTAssertEqual(report.skipped, [CarryReport.Skipped(name: "src", reason: .notThere)])
    }

    @concurrent
    func test_copy_ofAPartlyTrackedFolder_bringsOnlyTheIgnoredFilesTheWorktreeLacks() async {
        files.directory(source("log"))
        files.file(source("log/one.log"))
        files.file(source("log/two.log"))
        files.directory(target("log"))
        files.file(target("log/two.log"))
        tracked("log", holding: "log/.keep")
        status("!! log/one.log", "!! log/two.log", under: "log")

        let report = WorktreeCarry.copy(["log"], from: repo, into: worktree, on: .thisMac)

        XCTAssertEqual(report.carried, ["log"])
        XCTAssertEqual(files.copies, [[copy("log/one.log")]])
    }

    @concurrent
    func test_copy_refusesToWriteThroughASymlinkedParentInTheWorktree() async {
        let outside = root.appendingPathComponent("outside", isDirectory: true)
        files.directory(source("config"))
        files.file(source("config/a.secret"))
        files.directory(target("config"), resolved: outside)
        tracked("config", holding: "config/.keep")
        status("!! config/a.secret", under: "config")

        let report = WorktreeCarry.copy(["config"], from: repo, into: worktree, on: .thisMac)

        XCTAssertEqual(report.carried, [])
        XCTAssertEqual(report.skipped, [CarryReport.Skipped(name: "config", reason: .leavesTheWorkspace)])
        XCTAssertEqual(files.copies, [], "nothing may be written through the link")
    }

    @concurrent
    func test_copy_ofAPartlyTrackedFolder_refusesASymlinkPointingOut() async {
        files.directory(source("config"))
        files.file(source("config/out.link"), resolved: root.appendingPathComponent("bystander.txt"))
        files.directory(target("config"))
        tracked("config", holding: "config/.keep")
        status("!! config/out.link", under: "config")

        let report = WorktreeCarry.copy(["config"], from: repo, into: worktree, on: .thisMac)

        XCTAssertEqual(report.carried, [])
        XCTAssertEqual(report.skipped, [CarryReport.Skipped(name: "config", reason: .leavesTheWorkspace)])
        XCTAssertEqual(files.copies, [])
    }

    @concurrent
    func test_ignoredEntries_listsIgnoredFilesAndCollapsesIgnoredDirectories() async throws {
        status("!! .build/", "!! .env")

        XCTAssertEqual(
            WorktreeCarry.ignoredEntries(in: repo, chosen: [])?.resting, [".build", ".env"])
    }

    @concurrent
    func test_ignoredEntries_foldsAFolderThatSpraysIgnoredFiles() async throws {
        status("!! .env", "!! log/one.log", "!! log/two.log")

        XCTAssertEqual(WorktreeCarry.ignoredEntries(in: repo, chosen: [])?.resting, [".env", "log"])
    }

    @concurrent
    func test_ignoredEntries_keepsTheFoldedFilesReachableBehindTheFolder() async throws {
        status("!! .env", "!! log/one.log", "!! log/two.log")

        let catalog = try XCTUnwrap(WorktreeCarry.ignoredEntries(in: repo, chosen: []))

        XCTAssertEqual(catalog.resting, [".env", "log"], "at rest the folder stands in for its files")
        XCTAssertEqual(
            catalog.entries, [".env", "log", "log/one.log", "log/two.log"],
            "every file is still a row, sitting under the folder it folded into")
        XCTAssertEqual(catalog.fileCounts, ["log": 2], "so the row can say what it stands for")
    }

    @concurrent
    func test_ignoredEntries_doesNotFoldAFolderHoldingSomethingAlreadyChosen() async throws {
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

    @concurrent
    func test_ignoredEntries_doesNotFoldAFolderWhoseChildrenAreDirectories() async throws {
        status("!! pkg/.turbo/", "!! pkg/node_modules/")

        XCTAssertEqual(
            WorktreeCarry.ignoredEntries(in: repo, chosen: [])?.resting,
            ["pkg/.turbo", "pkg/node_modules"])
    }

    @concurrent
    func test_ignoredEntries_doesNotFoldASingleFile() async throws {
        status("!! config/master.key")

        XCTAssertEqual(
            WorktreeCarry.ignoredEntries(in: repo, chosen: [])?.resting, ["config/master.key"])
    }

    @concurrent
    func test_ignoredEntries_listsANestedIgnoredPathOnItsOwn() async throws {
        status("!! config/credentials/development.key")

        XCTAssertEqual(
            WorktreeCarry.ignoredEntries(in: repo, chosen: [])?.resting,
            ["config/credentials/development.key"])
    }

    @concurrent
    func test_ignoredEntries_leavesOutWhatGitTracks() async throws {
        status(" M tracked.txt", "?? new.txt", "!! .env")

        XCTAssertEqual(WorktreeCarry.ignoredEntries(in: repo, chosen: [])?.resting, [".env"])
    }

    @concurrent
    func test_ignoredEntries_isNilWhenTheFolderIsNotARepo() async {
        XCTAssertNil(WorktreeCarry.ignoredEntries(in: root, chosen: []))
    }

    @concurrent
    func test_copy_bringsANestedEntryUnderAParentTheWorktreeHas() async {
        files.file(source("config/credentials/development.key"))
        files.directory(target("config/credentials"))
        untracked("config/credentials/development.key")

        let report = WorktreeCarry.copy(
            ["config/credentials/development.key"], from: repo, into: worktree, on: .thisMac)

        XCTAssertEqual(report.carried, ["config/credentials/development.key"])
        XCTAssertEqual(report.skipped, [])
        XCTAssertEqual(files.copies, [[copy("config/credentials/development.key")]])
    }

    @concurrent
    func test_copy_bringsAnEntryWhoseParentTheWorktreeDoesNotHave() async {
        files.file(source(".claude/settings.local.json"))
        untracked(".claude/settings.local.json")

        let report = WorktreeCarry.copy([".claude/settings.local.json"], from: repo, into: worktree, on: .thisMac)

        XCTAssertEqual(report.carried, [".claude/settings.local.json"])
        XCTAssertEqual(files.copies, [[copy(".claude/settings.local.json")]], "the script makes the parent")
    }

    @concurrent
    func test_copy_refusesANestedPathGitTracks() async {
        files.file(source("config/database.yml"))
        tracked("config/database.yml", holding: "config/database.yml")

        let report = WorktreeCarry.copy(["config/database.yml"], from: repo, into: worktree, on: .thisMac)

        XCTAssertEqual(report.carried, [])
        XCTAssertEqual(report.skipped, [CarryReport.Skipped(name: "config/database.yml", reason: .tracked)])
    }

    @concurrent
    func test_copy_refusesANestedEntryThatClimbsOut() async {
        let report = WorktreeCarry.copy(["config/../../bystander.txt"], from: repo, into: worktree, on: .thisMac)

        XCTAssertEqual(report.carried, [])
        XCTAssertEqual(
            report.skipped,
            [CarryReport.Skipped(name: "config/../../bystander.txt", reason: .leavesTheWorkspace)])
        XCTAssertEqual(files.copies, [])
    }

    @concurrent
    func test_copy_reportsAnEntryThatIsNotThere() async {
        let report = WorktreeCarry.copy(["node_modules"], from: repo, into: worktree, on: .thisMac)

        XCTAssertEqual(report.carried, [])
        XCTAssertEqual(report.skipped, [CarryReport.Skipped(name: "node_modules", reason: .notThere)])
        XCTAssertEqual(files.copies, [])
    }

    @concurrent
    func test_copy_refusesATrackedPath() async {
        files.file(source("tracked.txt"))
        tracked("tracked.txt", holding: "tracked.txt")

        let report = WorktreeCarry.copy(["tracked.txt"], from: repo, into: worktree, on: .thisMac)

        XCTAssertEqual(report.carried, [])
        XCTAssertEqual(report.skipped, [CarryReport.Skipped(name: "tracked.txt", reason: .tracked)])
        XCTAssertEqual(
            files.copies, [], "the worktree has to still be clean, which is what refusing a tracked path buys")
    }

    @concurrent
    func test_copy_refusesAnEntryThatLeavesTheWorkspace() async {
        let report = WorktreeCarry.copy(["../bystander.txt"], from: repo, into: worktree, on: .thisMac)

        XCTAssertEqual(report.carried, [])
        XCTAssertEqual(
            report.skipped, [CarryReport.Skipped(name: "../bystander.txt", reason: .leavesTheWorkspace)])
    }

    @concurrent
    func test_copy_leavesADanglingSymlinkTheWorktreeAlreadyHas() async {
        files.directory(source("node_modules"))
        files.danglingLink(target("node_modules"))
        untracked("node_modules")

        let report = WorktreeCarry.copy(["node_modules"], from: repo, into: worktree, on: .thisMac)

        XCTAssertEqual(report.carried, [])
        XCTAssertEqual(
            report.skipped, [CarryReport.Skipped(name: "node_modules", reason: .alreadyInTheWorktree)])
        XCTAssertEqual(files.copies, [])
    }

    @concurrent
    func test_copy_refusesASymlinkPointingOutsideTheWorkspace() async {
        files.file(source(".env"), resolved: root.appendingPathComponent("shared/.env"))
        untracked(".env")

        let report = WorktreeCarry.copy([".env"], from: repo, into: worktree, on: .thisMac)

        XCTAssertEqual(report.carried, [])
        XCTAssertEqual(report.skipped, [CarryReport.Skipped(name: ".env", reason: .leavesTheWorkspace)])
        XCTAssertEqual(files.copies, [])
    }

    @concurrent
    func test_copy_refusesAnEntryTheWorktreeAlreadyHas() async {
        files.directory(source("node_modules"))
        files.directory(target("node_modules"))
        untracked("node_modules")

        let report = WorktreeCarry.copy(["node_modules"], from: repo, into: worktree, on: .thisMac)

        XCTAssertEqual(report.carried, [])
        XCTAssertEqual(
            report.skipped, [CarryReport.Skipped(name: "node_modules", reason: .alreadyInTheWorktree)])
        XCTAssertEqual(files.copies, [])
    }

    @concurrent
    func test_copy_reportsCpsCauseWhenTheCopyFails() async {
        files.directory(source("node_modules"))
        files.failCopies("cp: /carry/work/node_modules/pkg/locked.txt: Permission denied")
        untracked("node_modules")

        let report = WorktreeCarry.copy(["node_modules"], from: repo, into: worktree, on: .thisMac)

        XCTAssertEqual(report.carried, [])
        XCTAssertEqual(
            report.skipped, [CarryReport.Skipped(name: "node_modules", reason: .copyFailed("Permission denied"))])
    }

    @concurrent
    func test_copy_reportsAnEntryThatAppearedBetweenTheCheckAndTheCopy() async {
        files.file(source(".env"))
        files.appearsAfterTheCheck(target(".env"))
        untracked(".env")

        let report = WorktreeCarry.copy([".env"], from: repo, into: worktree, on: .thisMac)

        XCTAssertEqual(report.carried, [])
        XCTAssertEqual(report.skipped, [CarryReport.Skipped(name: ".env", reason: .alreadyInTheWorktree)])
    }

    @concurrent
    func test_copy_takesBackAnEntryWhoseRunTimedOut() async {
        files.directory(source("node_modules"))
        files.failCopyRuns(Subprocess.TimedOut())
        untracked("node_modules")

        let report = WorktreeCarry.copy(["node_modules"], from: repo, into: worktree, on: .thisMac)

        XCTAssertEqual(
            report.skipped,
            [CarryReport.Skipped(name: "node_modules", reason: .copyFailed("it ran past 10 minutes"))])
        XCTAssertEqual(runner.ran.last?.argv, ["rm", "-rf", "--", target("node_modules").path])
    }

    @concurrent
    func test_carried_namesWhatIsStillInTheWorktree_aFolderWithItsSlash() async {
        files.file(target(".env"))
        files.directory(target("node_modules"))
        files.danglingLink(target("dangling"))

        XCTAssertEqual(
            WorktreeCarry.carried(
                [".env", "node_modules", "gone", "dangling", "../outside"], in: worktree, on: .thisMac),
            [".env", "node_modules/"])
    }

    @concurrent
    func test_carried_listsEveryEntryWhenTheCheckCannotRun() async {
        files.failFacts()

        XCTAssertEqual(
            WorktreeCarry.carried([".env", "node_modules", "../outside"], in: worktree, on: .thisMac),
            [".env", "node_modules"], "the confirm may overstate what it deletes, never hide it")
    }

    @concurrent
    func test_carried_asksTheWorktreesMachine() async {
        let air = Machine.remote("air")
        files.file(target(".env"))

        XCTAssertEqual(WorktreeCarry.carried([".env"], in: worktree, on: air), [".env"])
        XCTAssertEqual(runner.ran.map(\.machine), [air])
    }

    private func source(_ name: String) -> URL { repo.appendingPathComponent(name) }

    private func target(_ name: String) -> URL { worktree.appendingPathComponent(name) }

    private func copy(_ name: String) -> FakeCarryFiles.Copy {
        FakeCarryFiles.Copy(from: source(name).path, to: target(name).path)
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
