import AgentSetup
import Foundation
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct OnboardingReadyTests {
    private typealias Target = OnboardingAgentStart.Target
    private static let local = URL(fileURLWithPath: "/test/local", isDirectory: true)
    private static let other = URL(fileURLWithPath: "/test/other", isDirectory: true)

    @Test(arguments: [AgentSetupState.current, .edited, .outdated, .newer, .conflict, .notInstalled])
    func onlyCurrentIntegrationsOutrankOtherInstalledAgents(state: AgentSetupState) {
        let ready = OnboardingReadyAgents()
        var reads: [ManagedAgent] = []
        var probe: ((Set<ManagedAgent>) -> Void)?
        ready.refresh(
            read: { agent, done in
                reads.append(agent)
                done(.success(agent == .pi ? state : .notInstalled))
            },
            probe: { probe = $0 })
        #expect(reads == [.claude, .pi, .agy])
        #expect(ready.isChecking)
        #expect(ready.agent == nil)
        probe?([.claude, .pi])
        #expect(!ready.isChecking)
        #expect(ready.agent == (state == .current ? .pi : .claude))
    }

    @Test func eachVisitRereadsIntegrationAndAnUnmountedVisitCannotPublish() {
        let ready = OnboardingReadyAgents()
        var prior: ((Set<ManagedAgent>) -> Void)?
        ready.refresh(
            read: { _, done in done(.success(.current)) }, probe: { prior = $0 },
            then: { _ in Issue.record("A closed visit applied an executable lookup") })
        ready.cancel()
        ready.refresh(
            read: { agent, done in done(.success(agent == .agy ? .current : .notInstalled)) },
            probe: { $0([.claude, .pi]) })
        #expect(ready.agent == .claude)
        prior?([.agy])
        #expect(ready.agent == .claude)
        ready.refresh(read: { _, done in done(.success(.current)) }, probe: { $0([]) })
        #expect(ready.agent == nil)
        ready.refresh(read: { _, done in done(.success(.current)) }, probe: { $0([.pi, .agy]) })
        #expect(ready.agent == .pi)
    }

    @Test func cancelingConfirmationKeepsTheOfferButDoesNotStart() throws {
        let ready = OnboardingReadyAgents()
        var reply: ((Set<ManagedAgent>) -> Void)?
        ready.refresh(
            read: { _, done in done(.success(.current)) }, probe: { reply = $0 },
            then: { _ in Issue.record("The canceled Start was confirmed") })
        ready.cancelConfirmation()
        let result = try #require(reply)
        result([.pi])
        #expect(ready.agent == .pi)
        #expect(!ready.isChecking)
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
        let request = OnboardingAgentStart(agent: .agy, target: Target(folder: Self.local, name: "Local"))
        var tabs = existing ? ["keep", "keep"] : []
        let place = request.open(
            find: { address in
                #expect(address == OnboardingWorkspaceList.Address(Self.local))
                return existing ? "open" : nil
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
            .init(agent: .claude, target: target), then: { Issue.record("Start finished") },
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
        var applied: OnboardingAgentStart?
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
        let request = OnboardingAgentStart(agent: .pi, target: target)
        var finished = false
        setup.start(request, then: { finished = true }, refused: { Issue.record("Start was refused") })
        #expect(applied == request)
        #expect(finished)
    }

    @Test func cancelingStartWhileWaitingForFoldersKeepsTheFooterAgentFree() throws {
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
            .init(agent: .pi, target: target), then: { Issue.record("The canceled Start finished") },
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
        var finished = false
        setup.finish { finished = true }
        #expect(committed == [Self.local])
        #expect(finished)
    }
}
