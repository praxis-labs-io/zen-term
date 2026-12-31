import ControlProtocol
import Foundation
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .reducedMotion, .scopedAppConfig)
struct MachineAddsTests {
    private final class Window {
        private(set) var asked: [MachineSetup] = []
        private(set) var card: MachineSetupOverlay?
        private(set) var notices: [MachineAddNotice] = []
        private(set) var retry: (() -> Void)?
        var isBusy = false
        var isOpen = true

        var host: MachineSetups.Host {
            MachineSetups.Host(
                present: { [self] setup, closed in
                    guard isOpen, !isBusy else { return false }
                    asked.append(setup)
                    card = MachineSetupOverlay(answering: setup, onClose: closed)
                    return true
                },
                close: { [self] in card = nil })
        }

        var session: MachineAdds.Session {
            MachineAdds.Session(host: host) { [self] notice, retry in
                guard isOpen else { return false }
                notices.append(notice)
                self.retry = retry
                return true
            }
        }
    }

    private final class Server {
        var machines: [TerminalKit.Machine]? = []
        var isRunning = true
    }

    private let cli = FakeMachineCLI()
    private let logins = MachineLogins(after: { _, _ in })
    private let server = Server()
    private let onboarding = Window()
    private let main = Window()
    private let adds: MachineAdds
    private static let missing = MachineRefused(kind: "hc_missing", message: "no hc")
    private static let refused = MachineRefused(kind: "unreachable", message: "Connection refused")

    init() {
        let zen = URL(fileURLWithPath: "/Applications/ZenTerm.app/Contents/MacOS/zen")
        adds = MachineAdds(
            access: MachineAdds.Access(
                machines: { [server] in server.machines },
                makeSetup: { [server, cli, logins] in
                    guard server.isRunning else { return nil }
                    return { job in
                        MachineSetup(job: job, runner: cli.runner, logins: logins) {
                            MachineLogins.loginAskpass(for: $0, program: zen, socketPath: "/tmp/c.sock")
                        }
                    }
                },
                hosts: { ["box", "air"] }),
            session: main.session)
        adds.onboardingOpened(in: onboarding.host)
    }

    private func start(_ target: String, run count: Int) async throws -> MachineSetup {
        adds.add(target)
        await cli.begun(count)
        return try #require(adds.running.last)
    }

    private func ask(_ target: String) throws {
        let token = try #require(cli.token(for: target))
        #expect(logins.ask("\(target)'s password: ", sshPID: 9, token: token, hangup: ControlHangup()) { _ in })
    }

    private func machine(_ target: String, _ state: TerminalKit.Machine.State = .connected) -> TerminalKit.Machine {
        TerminalKit.Machine(id: "id-\(target)", name: target, state: state, target: target)
    }

    @Test func aMachineAddedSinceTheListWasDrawn_isNotAddedAgain() async throws {
        server.machines = [machine("box", .unreachable)]
        adds.add("box")
        #expect(adds.running.isEmpty)

        _ = try await start("air", run: 1)
        adds.add("air")
        #expect(adds.running.count == 1)
        #expect(cli.calls.count == 1)
        cli.finish(.failure(CancellationError()))
    }

    @Test func removeOnlyDiscardsAnEndedUnlistedAttempt() async throws {
        let setup = try await start("box", run: 1)
        adds.removeAttempt("box")
        #expect(adds.running.first === setup)
        cli.finish(.failure(Self.refused))
        await setup.nextChange()
        server.machines = [machine("box")]
        adds.removeAttempt("box")
        #expect(adds.running.first === setup)
        server.machines = []
        adds.removeAttempt("box")
        #expect(adds.running.isEmpty)
        #expect(server.machines?.isEmpty == true)
    }

    @Test func correctingATypoReplacesOnlyTheFailedAttemptAfterSubmission() async throws {
        adds.add("me@boox:22", name: "Desk")
        await cli.begun(1)
        let failed = try #require(adds.running.first)
        cli.finish(.failure(Self.refused))
        await failed.nextChange()
        let row = try #require(MachineStepEntry(failed, machine: nil))
        #expect(row.action == .edit(MachineAdd(target: "me@boox:22", name: "Desk")))
        server.machines = [machine("taken")]
        adds.add("taken", replacing: row.id)
        #expect(adds.running.first === failed)
        adds.add("me@box:22", name: "Desk", replacing: row.id)
        await cli.begun(2)
        #expect(adds.running.count == 1)
        #expect(adds.running.first !== failed)
        cli.finish(.failure(CancellationError()))
    }

    @Test func nothingIsAdded_beforeTheServerListsItsMachines_orWithNoServer() {
        server.machines = nil
        adds.add("box")
        server.machines = []
        server.isRunning = false
        adds.add("box")
        #expect(adds.running.isEmpty)
    }

    @Test func aPrompt_opensOverOnboarding_andMovesToTheMainWindowAsItCloses() async throws {
        let setup = try await start("box", run: 1)
        try ask("box")
        #expect(onboarding.asked.last === setup)
        #expect(main.asked.isEmpty)

        adds.onboardingClosed()

        #expect(onboarding.card == nil)
        #expect(main.asked.last === setup)
        #expect(cli.calls.count == 1, "the add carries on, and does not start again")
        #expect(cli.deadlines.first?.isCancelled == false)
        cli.finish(.failure(CancellationError()))
    }

    @Test func aPromptForABusyWindow_waitsUntilItIsFree() async throws {
        let setup = try await start("box", run: 1)
        adds.onboardingClosed()
        main.isBusy = true
        try ask("box")
        #expect(main.asked.isEmpty)

        main.isBusy = false
        adds.windowIsFree()

        #expect(main.asked.last === setup)
        cli.finish(.failure(CancellationError()))
    }

    @Test func anInstall_waitsForAYes_whereverItIsAsked() async throws {
        let setup = try await start("box", run: 1)
        cli.finish(.failure(Self.missing))
        await setup.nextChange()
        #expect(onboarding.asked.last === setup)

        adds.onboardingClosed()

        #expect(main.asked.last === setup)
        #expect(cli.calls.count == 1)
        main.card?.cancel()
        #expect(cli.calls.count == 1)
        #expect(adds.running.isEmpty)
        #expect(main.notices.isEmpty, "a person who said no needs no toast")
    }

    @Test func aFailureAfterOnboarding_isReportedWithARetryThatConnectsAgain() async throws {
        let setup = try await start("box", run: 1)
        adds.onboardingClosed()
        cli.finish(.failure(Self.refused))
        await setup.nextChange()
        #expect(
            main.notices.map(\.toast) == [
                ToastContent(
                    variant: .warning, title: "Add Machine Failed", message: "Couldn't add box: Connection refused")
            ])
        #expect(adds.running.isEmpty)

        main.retry?()
        await cli.begun(2)
        try ask("box")
        #expect(main.asked.last === setup)
        cli.finish(.failure(CancellationError()))
    }

    @Test func aResultTheStepShowed_isNotToldTwice_butOneItNeverShowedIs() async throws {
        let box = try await start("box", run: 1)
        cli.finish(.failure(Self.refused))
        await box.nextChange()
        adds.resultsSeen()
        let air = try await start("air", run: 2)
        cli.finish(.success(AddedMachine(name: "air", target: "air")))
        await air.nextChange()
        #expect(main.notices.isEmpty, "the step says it while onboarding is open")

        adds.onboardingClosed()

        #expect(main.notices.map(\.toast.message) == ["air's workspaces are in the sidebar."])
        #expect(adds.running.isEmpty)
    }

    @Test func seeingAnAddStart_isNotSeeingHowItEnds() async throws {
        adds.onChange = { [weak adds] in adds?.resultsSeen() }
        let setup = try await start("box", run: 1)
        adds.onChange = nil
        adds.onboardingClosed()
        cli.finish(.failure(Self.refused))
        await setup.nextChange()
        #expect(main.notices.map(\.action) == [.retry])
    }

    @Test func aResultWithNoWindowOpen_waitsForOne() async throws {
        let setup = try await start("box", run: 1)
        adds.onboardingClosed()
        main.isOpen = false
        cli.finish(.success(AddedMachine(name: "box", target: "box")))
        await setup.nextChange()
        #expect(main.notices.isEmpty)

        main.isOpen = true
        adds.windowIsFree()
        adds.windowIsFree()

        #expect(main.notices.count == 1)
    }

    @Test func aLinuxMachineThatStopsItsProgramsAtLogout_keepsItsCommandInTheToast() async throws {
        let setup = try await start("box", run: 1)
        adds.onboardingClosed()
        cli.finish(
            .success(
                AddedMachine(
                    name: "box", target: "box", os: "linux", keepsRunningAfterLogout: false, lingerUser: "me")))
        await setup.nextChange()

        let notice = try #require(main.notices.first)
        #expect(notice.action == .copy(command: "sudo loginctl enable-linger -- me"))
        #expect(notice.toast.message?.contains("sudo loginctl enable-linger -- me") == true)
    }

    @Test func replay_showsAnAddStillRunning_andTakesItsNextPrompt() async throws {
        let setup = try await start("box", run: 1)
        adds.onboardingClosed()
        adds.onboardingOpened(in: onboarding.host)
        #expect(adds.running.map(ObjectIdentifier.init) == [ObjectIdentifier(setup)])

        try ask("box")

        #expect(onboarding.asked.last === setup)
        #expect(main.asked.isEmpty)
        cli.finish(.failure(CancellationError()))
    }

    @Test func aMachineRemovedLater_takesItsFinishedAddWithIt() async throws {
        let setup = try await start("box", run: 1)
        cli.finish(.success(AddedMachine(name: "box", target: "box")))
        await setup.nextChange()
        adds.machinesChanged()
        #expect(adds.running.count == 1, "the server has not listed it yet")

        server.machines = [machine("box")]
        adds.machinesChanged()
        #expect(adds.running.count == 1)
        server.machines = []
        adds.machinesChanged()
        #expect(adds.running.isEmpty)
    }

    @Test func aMachineListedBeforeItsAddEnds_isStillNoticedWhenItIsRemoved() async throws {
        let setup = try await start("box", run: 1)
        server.machines = [machine("box")]
        adds.machinesChanged()
        cli.finish(.success(AddedMachine(name: "box", target: "box")))
        await setup.nextChange()

        server.machines = []
        adds.machinesChanged()

        #expect(adds.running.isEmpty)
    }

    @Test func aCancelledAdd_keepsItsRow_asTheServerTakesItsMachineBack() async throws {
        let setup = try await start("box", run: 1)
        setup.cancel()
        server.machines = [machine("box")]
        adds.machinesChanged()
        server.machines = []
        adds.machinesChanged()
        #expect(adds.running.count == 1)
        cli.finish(.failure(CancellationError()))
    }

    @Test func aRetryThatFailsAtOnceTheSameWay_isReportedAgain() {
        adds.onboardingClosed()
        cli.targetTaken = true
        adds.add("box")
        #expect(main.notices.count == 1)
        main.retry?()
        #expect(main.notices.count == 2)
    }

    @Test func aCardReportingItsCloseLate_leavesTheNextOneUp() async throws {
        var shown: [MachineSetupOverlay] = []
        var hidden: [MachineSetupOverlay] = []
        let host = MachineSetups.Host.cards(
            show: {
                shown.append($0)
                return true
            }, hide: { hidden.append($0) })
        for target in ["box", "air"] {
            #expect(host.present(.neverRuns(.add(target: target, name: nil))) {})
        }

        shown[0].viewDidMoveToWindow()
        #expect(hidden.map(ObjectIdentifier.init) == [ObjectIdentifier(shown[0])])
        host.close()
        #expect(hidden.last === shown[1])
    }

    @Test func quitting_asksAndReportsNothingMore() async throws {
        let setup = try await start("box", run: 1)
        adds.stop()
        adds.onboardingClosed()
        try ask("box")
        cli.finish(.failure(Self.refused))
        await setup.nextChange()
        #expect(main.asked.isEmpty && onboarding.asked.isEmpty)
        #expect(main.notices.isEmpty)
    }
}
