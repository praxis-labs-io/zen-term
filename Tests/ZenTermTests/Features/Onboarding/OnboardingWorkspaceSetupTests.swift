import Foundation
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct OnboardingWorkspaceSetupTests {
    private typealias Row = OnboardingWorkspaceList.Row
    private typealias Address = OnboardingWorkspaceList.Address

    @Test func folderValidationReturnsToMainBeforeOpeningTabs() async {
        let access = OnboardingWorkspaceSetup.Access()
        let onMain = await withCheckedContinuation { continuation in
            access.validate([]) { _ in continuation.resume(returning: Thread.isMainThread) }
        }
        #expect(onMain)
    }

    @Test func choicesKeepOrderAndUnchosenRowsCannotBeRemoved() {
        let a = URL(fileURLWithPath: "/test/a")
        let b = URL(fileURLWithPath: "/test/b")
        let c = URL(fileURLWithPath: "/test/c")
        let running = Row(folder: b, name: "Open B", state: .open)
        var saved: [URL] = []
        let setup = OnboardingWorkspaceSetup(
            access: .init(session: { .init(rows: [running]) }), save: { saved = $0 })
        setup.refresh()
        setup.add([c, a, URL(fileURLWithPath: "/test/c/../c", isDirectory: true), b])
        #expect(setup.folders.map(\.path) == [c.path, a.path])
        #expect(saved == setup.folders)
        #expect(setup.list.rows.map(\.state) == [.open, .pending, .pending])
        setup.remove(Address(b))
        #expect(setup.folders.count == 2)
        setup.remove(Address(c))
        #expect(setup.folders == [a])
        #expect(saved == [a])
    }

    @Test func restorationMergesWithChoicesByMachineAndPath() {
        let folder = URL(fileURLWithPath: "/test/project")
        let entry = Workspace(title: "Configured", path: folder, tabs: [], env: [:])
        var session = OnboardingWorkspaceList.Session(isReady: false)
        let setup = OnboardingWorkspaceSetup(access: .init(session: { session }, load: { $0([entry]) }))
        #expect(setup.list.picker().isLoading)
        #expect(setup.list.picker().list.isEmpty)
        setup.refresh()
        #expect(setup.list.rows.map(\.state) == [.closed])
        setup.add([folder])
        #expect(setup.list.rows.map(\.state) == [.pending])

        session.rows = [
            Row(folder: folder, name: "On Lab", state: .open, machine: "Lab", machineID: "host-id"),
            Row(folder: folder, name: "Stale title", state: .closed),
            Row(folder: folder, name: "Restored", state: .open),
        ]
        session.isReady = true
        setup.changed()
        #expect(setup.folders == [folder])
        #expect(!setup.list.isLoading)
        #expect(setup.list.rows.map(\.name) == ["On Lab", "Restored"])
        #expect(setup.list.picker().list.map(\.name) == ["On Lab", "Restored"])
        #expect(setup.list.rows.map(\.isChosen) == [false, true])
        setup.remove(Address(folder))
        #expect(setup.folders.isEmpty)
        #expect(setup.list.rows.map(\.name) == ["On Lab", "Restored"])
        #expect(setup.list.rows.map(\.state) == [.open, .open])
        #expect(setup.list.rows.allSatisfy { !$0.isChosen })
    }

    @Test func anEmptySettledSessionUsesHomeButARealHomeIsAnOpenRow() {
        let setup = OnboardingWorkspaceSetup()
        setup.refresh()
        #expect(setup.list.rows.isEmpty)
        #expect(setup.list.picker().list.map(\.name) == ["Home"])
        let restored = Row(folder: URL(fileURLWithPath: "/test/home"), name: "Home", state: .open)
        let replay = OnboardingWorkspaceSetup(access: .init(session: { .init(rows: [restored]) }))
        replay.refresh()
        #expect(replay.list.rows == [restored])
    }

    @Test func samePathOnAnotherMachineDoesNotBlockAFolderChoice() {
        let folder = URL(fileURLWithPath: "/test/project")
        let remote = Row(folder: folder, name: "Lab Work", state: .open, machine: "New Name", machineID: "lab")
        let remoteConfig = Row(folder: folder, name: "Config", state: .closed, machine: "Old Name", machineID: "lab")
        let setup = OnboardingWorkspaceSetup(
            access: .init(session: { .init(rows: [remote]) }, loadRemote: { $0([remoteConfig]) }))
        setup.refresh()
        setup.add([folder])
        #expect(setup.list.rows.map(\.name) == ["Lab Work", "project"])
        #expect(setup.list.picker().list.map(\.machine) == ["New Name", nil])
        #expect(setup.folders == [folder])
    }

    @Test func finishWaitsForBothConfigAndSessionThenChecksFoldersOnce() {
        let folder = URL(fileURLWithPath: "/test/project")
        var ready = false
        var reads: [([Workspace]) -> Void] = []
        var checks: [(Set<URL>) -> Void] = []
        var commits: [[URL]] = []
        var finished = 0
        let setup = OnboardingWorkspaceSetup(
            folders: [folder],
            access: .init(
                session: { .init(isReady: ready) },
                load: { reads.append($0) },
                validate: { _, done in checks.append(done) },
                commit: { folders, existing, _ in
                    #expect(existing == [folder])
                    commits.append(folders)
                    return true
                }))
        setup.refresh()
        setup.finish { finished += 1 }
        reads[0]([])
        #expect(checks.isEmpty)
        reads[1]([])
        #expect(checks.isEmpty)
        ready = true
        setup.changed()
        setup.changed()
        #expect(checks.count == 1)
        #expect(commits.isEmpty)
        checks.first?([folder])
        setup.changed()
        #expect(commits == [[folder]])
        #expect(finished == 1)
    }

    @Test func closingBeforeValidationLeavesChoicesUnapplied() throws {
        let folder = URL(fileURLWithPath: "/test/project")
        var check: ((Set<URL>) -> Void)?
        let setup = OnboardingWorkspaceSetup(
            folders: [folder],
            access: .init(
                validate: { _, done in check = done },
                commit: { _, _, _ in
                    Issue.record("A closed visit committed folders")
                    return true
                }))
        setup.finish { Issue.record("A closed visit finished") }
        let complete = try #require(check)
        setup.cancel()
        complete([folder])
        #expect(setup.folders == [folder])
    }

    @Test func endingWithoutChoicesWaitsForTheSessionWithoutOpeningAnything() {
        var hasWindow = false
        var finished = false
        let setup = OnboardingWorkspaceSetup(
            access: .init(
                session: { .init(isReady: false, hasWindow: hasWindow) },
                commit: { _, _, _ in
                    Issue.record("No folders to open")
                    return true
                }))
        setup.finish { finished = true }
        #expect(!finished)
        hasWindow = true
        setup.changed()
        #expect(finished)
    }

    @Test func skipsMissingFoldersAndReusesTheFirstSuccessfulChoiceBeforeOpeningOthers() {
        let gone = URL(fileURLWithPath: "/test/gone")
        let kept = URL(fileURLWithPath: "/test/kept")
        let closed = URL(fileURLWithPath: "/test/closed")
        let new = URL(fileURLWithPath: "/test/new")
        let entry = Workspace(title: "Configured name", path: closed, tabs: [], env: ["TEST": "value"])
        var created: [URL] = []
        let result = OnboardingFolderOpen.apply(
            [gone, kept, closed, new], existing: [kept, closed, new], configured: [entry],
            reuse: { address in
                #expect(address.machineID == nil)
                return address == Address(kept) ? "existing with tabs" : nil
            },
            create: { folder, config in
                #expect(config == (folder == closed ? entry : nil))
                created.append(folder)
                return folder.lastPathComponent
            })
        #expect(created == [closed, new])
        #expect(result.landings == ["existing with tabs", "closed", "new"])
        #expect(result.missing == [gone])
    }
}
