import ControlProtocol
import Foundation
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
@Suite(.leakChecked)
struct MachineSetupTests {
    private let cli = FakeMachineCLI()
    private let logins = MachineLogins(after: { _, _ in })
    private static let zen = URL(fileURLWithPath: "/Applications/ZenTerm.app/Contents/MacOS/zen")
    private static let box = AddedMachine(name: "box", target: "me@box", os: "linux")

    private func setup(_ job: MachineSetup.Job) -> MachineSetup {
        MachineSetup(job: job, runner: cli.runner, logins: logins) {
            MachineLogins.loginAskpass(for: $0, program: Self.zen, socketPath: "/tmp/c.sock")
        }
    }

    private func token(of call: FakeMachineCLI.Call?) -> String? {
        guard case .add(_, let token) = call else { return nil }
        return token
    }

    @Test func anAdd_logsInThroughItsOwnAskpass_showsSSHsQuestion_andEndsAdded() async throws {
        let setup = setup(.add(target: "me@box", name: "box"))
        setup.start()
        await waitUntil("add to run") { cli.isWaiting }

        #expect(setup.state == .running(.logIn))
        let token = try #require(token(of: cli.calls.first))
        #expect(cli.calls == [.add(MachineAdd(target: "me@box", name: "box"), token: token)])

        var answered: Result<AskpassAnswer, ControlError>?
        _ = logins.ask("me@box's password: ", sshPID: 9, token: token, hangup: ControlHangup()) { answered = $0 }
        #expect(
            setup.state
                == .asking(
                    MachineLoginQuestion(prompt: .secret(headline: "Enter your password"), isRetry: false),
                    during: .logIn))
        setup.answer(AskpassAnswer("hunter2"))
        #expect(try answered?.get().text == "hunter2")
        #expect(setup.state == .running(.logIn))

        cli.finish(.success(Self.box))
        await waitUntil("the add to end") { setup.state == .done(.added(Self.box)) }
        #expect(!logins.ask("Password: ", sshPID: 9, token: token, hangup: ControlHangup()) { _ in })
    }

    @Test func aMissingServer_waitsForAYes_thenReruns_withInstall_onTheSameLogin() async throws {
        let setup = setup(.add(target: "me@box", name: nil))
        setup.start()
        await waitUntil("add to run") { cli.isWaiting }
        let missing = MachineRefused(kind: "hc_missing", message: "me@box has no hc")
        cli.finish(.failure(missing))
        await waitUntil("the offer") { setup.state == .offeringInstall(missing) }
        #expect(cli.calls.count == 1, "nothing installs before the yes")

        setup.install()
        await waitUntil("the rerun") { cli.isWaiting }
        #expect(setup.state == .running(.install))
        let first = token(of: cli.calls.first)
        #expect(cli.calls.last == .add(MachineAdd(target: "me@box", installs: true), token: first))

        cli.finish(.success(Self.box))
        await waitUntil("the add to end") { setup.state == .done(.added(Self.box)) }
    }

    @Test func anIncompatibleServer_isOfferedAnInstallToo_butAnInstallThatStillFails_endsFailed() async {
        let setup = setup(.add(target: "box", name: nil))
        setup.start()
        await waitUntil("add to run") { cli.isWaiting }
        let old = MachineRefused(kind: "incompatible", message: "box runs hc 0.0.1")
        cli.finish(.failure(old))
        await waitUntil("the offer") { setup.state == .offeringInstall(old) }

        setup.install()
        await waitUntil("the rerun") { cli.isWaiting }
        cli.finish(.failure(old))
        await waitUntil("the failure") { setup.state == .failed("box runs hc 0.0.1") }
    }

    @Test func anyOtherRefusal_endsFailed_withItsMessage_andOffersNoInstall() async {
        let setup = setup(.add(target: "box", name: nil))
        setup.start()
        await waitUntil("add to run") { cli.isWaiting }
        cli.finish(.failure(MachineRefused(kind: "needs_login", message: "logging in to box failed")))

        await waitUntil("the failure") { setup.state == .failed("logging in to box failed") }
        setup.install()
        #expect(cli.calls.count == 1)
    }

    @Test func logInAndUpdate_runTheirMachineChange_onTheNamedMachine() async {
        let logIn = setup(.logIn(machine: "air"))
        logIn.start()
        await waitUntil("login to run") { cli.isWaiting }
        guard case .change(.logIn(let askpass?), "air") = cli.calls.last else {
            Issue.record("\(cli.calls)")
            return
        }
        #expect(askpass.program == Self.zen)
        cli.finish(.success(Self.box))
        await waitUntil("logged in") { logIn.state == .done(.loggedIn) }

        let update = setup(.update(machine: "air"))
        update.start()
        await waitUntil("update to run") { cli.isWaiting }
        #expect(update.state == .running(.update))
        #expect(cli.calls.last == .change(.update, machine: "air"))
        cli.finish(.success(Self.box))
        await waitUntil("updated") { update.state == .done(.updated) }
    }

    @Test func aCancel_declinesSSHsQuestion_andDropsWhatTheRunEndsWith() async throws {
        let setup = setup(.add(target: "box", name: nil))
        setup.start()
        await waitUntil("add to run") { cli.isWaiting }
        let token = try #require(token(of: cli.calls.first))
        var answered: Result<AskpassAnswer, ControlError>?
        _ = logins.ask("Continue (yes/no)? ", sshPID: 9, token: token, hangup: ControlHangup()) { answered = $0 }

        setup.cancel()

        #expect(throws: ControlError.self) { try answered?.get() }
        #expect(setup.state == .idle)
        cli.finish(.success(Self.box))
        await Task.yield()
        #expect(setup.state == .idle)
    }

    @Test func installStatesItsConsequence_forAMissingAndAnOldServer() {
        let missing = MachineSetup.installPrompt(for: MachineRefused(kind: "hc_missing", message: ""), target: "box")
        let old = MachineSetup.installPrompt(for: MachineRefused(kind: "incompatible", message: ""), target: "box")

        guard case .message(let missingText) = missing.body, case .message(let oldText) = old.body else {
            Issue.record("an install prompt is a message")
            return
        }
        #expect(
            missingText
                == "box has no ZenTerm Server. Installing copies it into your home folder on box and starts it there."
        )
        #expect(oldText.hasPrefix("box's ZenTerm Server is too old to connect to."))
        #expect(missing.confirmLabel == "Install")
    }

    @Test func anAddedMachine_saysWhatItStillNeeds() {
        let linux = AddedMachine(
            name: "box", target: "box", os: "linux", keepsRunningAfterLogout: false, lingerUser: "me")
        let odd = AddedMachine(name: "box", target: "box", keepsRunningAfterLogout: false, lingerUser: "o'brien x")
        let mac = AddedMachine(name: "air", target: "air", os: "macos", keepsRunningAfterLogout: nil)

        #expect(linux.lingerCommand == "sudo loginctl enable-linger -- me")
        #expect(odd.lingerCommand == #"sudo loginctl enable-linger -- 'o'\''brien x'"#)
        #expect(mac.lingerCommand == nil)
        #expect(mac.asksBeforeReadingFolders)
        #expect(!linux.asksBeforeReadingFolders)
    }

    @Test func aQuestion_stopsTheRunsClock_untilItIsAnswered() async throws {
        let setup = setup(.add(target: "me@box", name: nil))
        setup.start()
        await waitUntil("add to run") { cli.isWaiting }
        let deadline = try #require(cli.deadlines.first)
        let token = try #require(token(of: cli.calls.first))
        #expect(deadline.ends() != .distantFuture)

        _ = logins.ask("me@box's password: ", sshPID: 9, token: token, hangup: ControlHangup()) { _ in }
        #expect(deadline.ends() == .distantFuture, "a person typing a code spends none of the CLI's time")
        setup.answer(AskpassAnswer("hunter2"))
        #expect(deadline.ends() != .distantFuture)

        cli.finish(.success(Self.box))
        await waitUntil("the add to end") { setup.state == .done(.added(Self.box)) }
    }

    @Test func aDeclinedQuestion_endsTheLogin_soSSHsNextPromptFails_andARetryAsksAgain() async throws {
        let setup = setup(.add(target: "me@box", name: nil))
        setup.start()
        await waitUntil("add to run") { cli.isWaiting }
        let first = try #require(token(of: cli.calls.first))
        _ = logins.ask("me@box's password: ", sshPID: 9, token: first, hangup: ControlHangup()) { _ in }

        setup.decline()

        #expect(!logins.ask("me@box's password: ", sshPID: 9, token: first, hangup: ControlHangup()) { _ in })
        #expect(setup.state == .running(.logIn), "the card waits for the CLI to give up")
        cli.finish(.failure(MachineRefused(kind: "needs_login", message: "logging in to me@box failed")))
        await waitUntil("the failure") { setup.state == .failed("logging in to me@box failed") }

        setup.start()
        await waitUntil("the retry") { cli.isWaiting }
        let retry = try #require(token(of: cli.calls.last))
        #expect(retry != first)
        #expect(logins.ask("me@box's password: ", sshPID: 9, token: retry, hangup: ControlHangup()) { _ in })
        setup.decline()
        cli.finish(.failure(MachineRefused(kind: "needs_login", message: "logging in to me@box failed")))
        await waitUntil("the second failure") { !setup.isRunning }
    }

    @Test func cancellingAnAdd_stopsTheCLI_andHandsWhatItMayHaveAddedToTheSweep() async throws {
        cli.existing = ["c1", "c2"]
        let setup = setup(.add(target: "me@box", name: nil))
        setup.start()
        await waitUntil("add to run") { cli.isWaiting }
        #expect(cli.started == ["me@box"])
        #expect(setup.canStop)

        setup.cancel()

        #expect(cli.deadlines.first?.isCancelled == true)
        #expect(cli.abandoned == [.init(target: "me@box", existing: ["c1", "c2"])])
        #expect(setup.state == .idle)
        cli.finish(.failure(CancellationError()))
    }

    @Test func cancellingALogIn_stopsTheCLI_andRemovesNothing() async throws {
        let setup = setup(.logIn(machine: "air"))
        setup.start()
        await waitUntil("login to run") { cli.isWaiting }

        setup.cancel()

        #expect(cli.deadlines.first?.isCancelled == true)
        #expect(cli.abandoned.isEmpty)
        cli.finish(.failure(CancellationError()))
    }

    @Test func anInstallOrUpdate_cannotBeStopped() async throws {
        let update = setup(.update(machine: "air"))
        update.start()
        await waitUntil("update to run") { cli.isWaiting }
        #expect(!update.canStop)

        update.cancel()

        #expect(cli.deadlines.first?.isCancelled == false)
        #expect(update.state == .running(.update))
        cli.finish(.success(Self.box))
        await waitUntil("the update to end") { update.state == .done(.updated) }
    }

    @Test func anAddOfATargetAnotherWindowIsAdding_failsWithoutRunning() {
        cli.targetTaken = true
        let setup = setup(.add(target: "me@box", name: nil))

        setup.start()

        #expect(setup.state == .failed("another window is adding it."))
        #expect(cli.calls.isEmpty)
    }

    @Test func anAddThatEnds_letsTheTargetGo_butAnInstallOfferKeepsIt() async {
        let setup = setup(.add(target: "me@box", name: nil))
        setup.start()
        await waitUntil("add to run") { cli.isWaiting }

        cli.finish(.failure(MachineRefused(kind: "hc_missing", message: "me@box has no hc")))
        await waitUntil("the install offer") {
            if case .offeringInstall = setup.state { return true }
            return false
        }
        #expect(cli.released.isEmpty, "installing is the same add")

        setup.install()
        await waitUntil("the install to run") { cli.isWaiting }
        cli.finish(.failure(MachineRefused(kind: "unreachable", message: "me@box went away")))
        await waitUntil("the failure") { cli.released == ["me@box"] }
    }

    @Test func cancellingAnInstallOffer_letsTheTargetGo_withoutCleanup() async {
        let setup = setup(.add(target: "me@box", name: nil))
        setup.start()
        await waitUntil("add to run") { cli.isWaiting }
        cli.finish(.failure(MachineRefused(kind: "hc_missing", message: "me@box has no hc")))
        await waitUntil("the install offer") { !cli.isWaiting && setup.state != .running(.logIn) }

        setup.cancel()

        #expect(cli.released == ["me@box"])
        #expect(cli.abandoned.isEmpty)
    }
}
