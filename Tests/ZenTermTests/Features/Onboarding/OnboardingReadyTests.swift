import AgentSetup
import Foundation
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct OnboardingReadyTests {
    private typealias Target = OnboardingAgentStart.Target
    private typealias ProbeResult = OnboardingReadyAgents.ProbeResult
    private static let local = URL(fileURLWithPath: "/test/local", isDirectory: true)
    private static let other = URL(fileURLWithPath: "/test/other", isDirectory: true)

    @Test(arguments: [AgentSetupState.current, .edited, .outdated, .newer, .conflict, .notInstalled])
    func onlyCurrentIntegrationsOutrankOtherInstalledAgents(state: AgentSetupState) {
        let ready = OnboardingReadyAgents()
        var reads: [ManagedAgent] = []
        var probe: ((ProbeResult) -> Void)?
        ready.refresh(
            read: { agent, done in
                reads.append(agent)
                done(.success(agent == .pi ? state : .notInstalled))
            },
            probe: { probe = $0 })
        #expect(reads == [.claude, .pi, .agy])
        #expect(ready.isChecking)
        #expect(ready.agent == nil)
        probe?(.found([.claude, .pi]))
        #expect(!ready.isChecking)
        #expect(ready.agent == (state == .current ? .pi : .claude))
        #expect(ready.isConnected == (state == .current))
    }

    @Test func eachVisitRereadsIntegrationAndAnUnmountedVisitCannotPublish() {
        let ready = OnboardingReadyAgents()
        var prior: ((ProbeResult) -> Void)?
        ready.refresh(
            read: { _, done in done(.success(.current)) }, probe: { prior = $0 },
            then: { _ in Issue.record("A closed visit applied an executable lookup") })
        ready.cancel()
        #expect(!ready.isConnected)
        ready.refresh(
            read: { agent, done in done(.success(agent == .agy ? .current : .notInstalled)) },
            probe: { $0(.found([.claude, .pi])) })
        #expect(ready.agent == .claude)
        prior?(.found([.agy]))
        #expect(ready.agent == .claude)
        ready.refresh(read: { _, done in done(.success(.current)) }, probe: { $0(.found([])) })
        #expect(ready.agent == nil)
        ready.refresh(read: { _, done in done(.success(.current)) }, probe: { $0(.found([.pi, .agy])) })
        #expect(ready.agent == .pi)
    }

    @Test func cancelingConfirmationKeepsTheOfferButDoesNotStart() throws {
        let ready = OnboardingReadyAgents()
        var reply: ((ProbeResult) -> Void)?
        ready.refresh(
            read: { _, done in done(.success(.current)) }, probe: { reply = $0 },
            then: { _ in Issue.record("The canceled Start was confirmed") })
        ready.cancelConfirmation()
        let result = try #require(reply)
        result(.found([.pi]))
        #expect(ready.agent == .pi)
        #expect(!ready.isChecking)
    }

    @Test func aBackgroundZshProbeReadsInteractiveStartupWithoutTakingTheTerminal() {
        let zsh = OnboardingReadyAgents.probeArguments(in: ["/opt/homebrew/bin/zsh"])
        #expect(zsh.prefix(5) == ["/opt/homebrew/bin/zsh", "-l", "-i", "+m", "-c"])
        let fish = OnboardingReadyAgents.probeArguments(in: ["/opt/homebrew/bin/fish"])
        #expect(!fish.contains("+m"))
    }

    @Test func aFailedProbeIsNotAnEmptySuccessfulCheck() {
        let result = OnboardingReadyAgents.interpret
        #expect(result(.failure(Subprocess.TimedOut())) == .failed)
        #expect(result(.success(.init(status: 1, stdout: "", stderr: "could not start shell"))) == .failed)
        #expect(result(.success(.init(status: 0, stdout: "zenterm-found-pi", stderr: ""))) == .failed)
        #expect(result(.success(.init(status: 0, stdout: "zenterm-probe-complete", stderr: ""))) == .found([]))
        let output = "zenterm-found-pi\nzenterm-probe-complete"
        #expect(result(.success(.init(status: 0, stdout: output, stderr: ""))) == .found([.pi]))
    }

    @Test func forbidsARemoteCurrentPathEvenWhenItMatchesALocalWorkspace() {
        let open = OnboardingWorkspaceList.Row(folder: Self.local, name: "Local", state: .open)
        var remote = OnboardingWorkspaceList.Row(folder: Self.local, name: "Remote", state: .open, machineID: "lab")
        remote.isCurrent = true
        let session = OnboardingWorkspaceList.Session(rows: [remote, open])
        #expect(Target.resolve(folders: [], in: session, known: session.rows) == nil)
        let selected = Target.resolve(folders: [Self.local, Self.other], in: session, known: session.rows)
        #expect(selected == Target(folder: Self.local, name: "Local"))
        #expect(Target.resolve(folders: [Self.local], in: .init(isReady: false), known: []) == nil)
    }

    @Test(arguments: [true, false])
    func startPassesTheExactFolderAndProgramToOneNewTab(existing: Bool) {
        let open = OnboardingWorkspaceList.OpenWorkspace(window: 42, id: WorkspaceID(raw: 1))
        let target = Target(folder: Self.local, name: "Local", openWorkspace: existing ? open : nil)
        let request = OnboardingAgentStart(agent: .agy, target: target)
        var tabs = existing ? ["keep", "keep"] : []
        let place = request.open(
            find: { address, shown in
                #expect(address == OnboardingWorkspaceList.Address(Self.local))
                #expect(shown == (existing ? open : nil))
                return shown == open ? "open" : nil
            },
            append: { place, folder, program in
                #expect(place == "open")
                #expect(folder == Self.local)
                tabs.append(program.command)
                return place
            },
            create: { target, program in
                #expect(target == request.target)
                tabs = [program.command]
                return "new"
            })
        #expect(place == (existing ? "open" : "new"))
        #expect(tabs == (existing ? ["keep", "keep", "zen agy"] : ["zen agy"]))
    }

    @Test func aConfiguredFolderSkipsOnlyTheHiddenLaunchHome() {
        typealias Open = OnboardingWorkspaceList.OpenWorkspace
        let path = OnboardingWorkspaceList.Address(URL(fileURLWithPath: "/home"))
        let home = Open(window: 42, id: WorkspaceID(raw: 1))
        #expect(!home.matches(path, at: path, excluding: home))
        #expect(home.matches(path, at: path, excluding: nil))
        #expect(Open(window: 43, id: home.id).matches(path, at: path, excluding: home))
        #expect(Open(window: 42, id: WorkspaceID(raw: 2)).matches(path, at: path, excluding: home))
    }

    @Test func aClosedConfiguredWorkspaceOpensItsSavedTabsBeforeAddingTheAgent() {
        let target = Target(folder: Self.local, name: "Configured Project")
        let request = OnboardingAgentStart(agent: .claude, target: target)
        var tabs: [String] = []
        let place = request.open(
            find: { _, _ in nil },
            reopen: { address in
                #expect(address == OnboardingWorkspaceList.Address(Self.local))
                tabs = ["Editor", "Tests"]
                return "configured"
            },
            append: { place, folder, program in
                #expect(place == "configured")
                #expect(folder == Self.local)
                tabs.append(program.command)
                return place
            },
            create: { _, _ in
                Issue.record("Start bypassed the configured workspace layout")
                return "new"
            })
        #expect(place == "configured")
        #expect(tabs == ["Editor", "Tests", "claude"])
    }

    @Test func openWorkspacesAtTheSamePathDoNotReplaceTheOneShown() throws {
        var first = OnboardingWorkspaceList.Row(folder: Self.local, name: "Project A", state: .open)
        first.openWorkspace = .init(window: 42, id: WorkspaceID(raw: 1))
        var second = OnboardingWorkspaceList.Row(folder: Self.local, name: "Project B", state: .open)
        second.openWorkspace = .init(window: 43, id: WorkspaceID(raw: 1))
        let session = OnboardingWorkspaceList.Session(rows: [first, second])
        let target = try #require(Target.resolve(folders: [Self.local], in: session, known: session.rows))
        #expect(target.name == first.name)
        let place: Int? = OnboardingAgentStart(agent: .pi, target: target).open(
            find: { _, shown in
                #expect(shown == first.openWorkspace)
                return nil
            },
            append: { _, _, _ in
                Issue.record("Start added a tab to the wrong workspace")
                return nil
            },
            create: { _, _ in
                Issue.record("Start replaced the workspace it had named")
                return 1
            })
        #expect(place == nil)
    }

    @Test(arguments: [true, false])
    func checkingTheShownProjectNeverLaunchesInAnAlternateFolder(projectChanges: Bool) throws {
        var active = OnboardingWorkspaceList.Row(folder: Self.local, name: "Local", state: .open)
        active.isCurrent = true
        var check: ((Set<URL>) -> Void)?
        let setup = OnboardingWorkspaceSetup(
            access: .init(
                session: { .init(rows: [active]) },
                validate: { paths, done in
                    #expect(paths == [Self.local])
                    check = done
                },
                start: { _, _, _, _ in
                    Issue.record("A refused Start ran an agent")
                    return true
                }))
        let target = try #require(setup.agentTarget)
        var refused = false
        setup.start(
            .agent(.init(agent: .claude, target: target)), then: { Issue.record("Start finished") },
            refused: { refused = true })
        if projectChanges {
            active = OnboardingWorkspaceList.Row(folder: Self.other, name: "Different Project", state: .open)
            active.isCurrent = true
        }
        let validated = try #require(check)
        validated(projectChanges ? [Self.local] : [])
        #expect(refused)
        #expect(!setup.isFinishing)
    }

    @Test func startOpensTheShownProjectAndKeepsTheOtherStagedFolders() throws {
        var applied: OnboardingWorkspaceSetup.Launch?
        let setup = OnboardingWorkspaceSetup(
            folders: [Self.local, Self.other],
            access: .init(
                validate: { _, done in done([Self.local, Self.other]) },
                commit: { _, _, _ in
                    Issue.record("Start used the agent-free finish path")
                    return false
                },
                start: { request, folders, existing, _ in
                    #expect(folders == [Self.local, Self.other])
                    #expect(existing == [Self.local, Self.other])
                    applied = request
                    return true
                }))
        let target = try #require(setup.agentTarget)
        #expect(target.folder == Self.local)
        let request = OnboardingWorkspaceSetup.Launch.agent(.init(agent: .pi, target: target))
        var finished = false
        setup.start(request, then: { finished = true }, refused: { Issue.record("Start was refused") })
        #expect(applied == request)
        #expect(finished)
    }

    @Test(arguments: [true, false])
    func cancelingStartWhileWaitingForFoldersKeepsTheFooterAgentFree(lesson: Bool) throws {
        var validate: [((Set<URL>) -> Void)] = []
        var committed: [URL] = []
        let setup = OnboardingWorkspaceSetup(
            folders: [Self.local],
            access: .init(
                validate: { _, done in validate.append(done) },
                commit: { folders, _, _ in
                    committed = folders
                    return true
                },
                start: { _, _, _, _ in
                    Issue.record("The canceled Start ran an agent")
                    return true
                }))
        let target = try #require(setup.agentTarget)
        setup.start(
            lesson ? .lesson(.init(agent: .pi)) : .agent(.init(agent: .pi, target: target)),
            then: { Issue.record("The canceled Start finished") },
            refused: { Issue.record("The canceled Start reported a refusal") })
        #expect(setup.isFinishing)
        setup.cancel()
        #expect(!setup.isFinishing)
        #expect(setup.folders == [Self.local])
        var finished = false
        setup.finish { finished = true }
        #expect(validate.count == 2)
        validate.first?([Self.local])
        #expect(!finished)
        validate.last?([Self.local])
        #expect(committed == [Self.local])
        #expect(finished)
    }

    @Test func choosingAnOpenLocalProjectStagesItButFinishingDoesNotStartAnAgent() {
        let open = OnboardingWorkspaceList.Row(folder: Self.local, name: "Local", state: .open)
        var committed: [URL] = []
        let setup = OnboardingWorkspaceSetup(
            access: .init(
                session: { .init(rows: [open]) },
                validate: { _, done in done([Self.local]) },
                commit: { folders, _, _ in
                    committed = folders
                    return true
                },
                start: { _, _, _, _ in
                    Issue.record("Finish started an agent")
                    return true
                }))
        #expect(setup.agentTarget == nil)
        setup.add([Self.local], includingOpen: true)
        #expect(setup.agentTarget == Target(folder: Self.local, name: "Local"))
        #expect(setup.list.rows.first?.isChosen == true)
        setup.remove(open.address)
        #expect(setup.agentTarget == nil)
        #expect(setup.list.rows == [open])
        setup.add([Self.local], includingOpen: true)
        var finished = false
        setup.finish { finished = true }
        #expect(committed == [Self.local])
        #expect(finished)
    }
}
