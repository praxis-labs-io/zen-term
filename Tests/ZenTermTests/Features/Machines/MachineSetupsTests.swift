import AppKit
import ControlProtocol
import Foundation
import TerminalKit
import Testing

@testable import ZenTerm

@MainActor
@Suite(.leakChecked, .reducedMotion)
struct MachineSetupsTests {
    // A window that shows one setup card at a time.
    private final class Window {
        private(set) var presented: [MachineSetup] = []
        private(set) var card: MachineSetupOverlay?
        private(set) var closes = 0
        var isBusy = false
        private var closed: [() -> Void] = []

        var host: MachineSetups.Host {
            MachineSetups.Host(
                present: { [self] setup, closed in
                    guard !isBusy else { return false }
                    #expect(card == nil, "one card at a time")
                    presented.append(setup)
                    self.closed.append(closed)
                    card = MachineSetupOverlay(answering: setup, onClose: closed)
                    return true
                },
                close: { [self] in
                    closes += 1
                    card?.animateOut {}
                    card = nil
                })
        }

        func openSomethingElse() {
            isBusy = true
            card?.animateOut {}
            card = nil
        }

        func reportClosed(presentation: Int) { closed[presentation]() }
    }

    private final class Answer {
        var result: Result<AskpassAnswer, ControlError>?
        var text: String? { try? result?.get().text }
        var isRefused: Bool {
            if case .failure = result { return true }
            return false
        }
    }

    private let cli = FakeMachineCLI()
    private let logins = MachineLogins(after: { _, _ in })
    private let setups = MachineSetups()
    private let window = Window()
    private static let zen = URL(fileURLWithPath: "/Applications/ZenTerm.app/Contents/MacOS/zen")
    private static let missing = MachineRefused(kind: "hc_missing", message: "no hc")
    private static let offer = MachineSetup.State.offeringInstall(missing)

    private func add(_ target: String, run count: Int) async -> MachineSetup {
        let setup = MachineSetup(job: .add(target: target, name: nil), runner: cli.runner, logins: logins) {
            MachineLogins.loginAskpass(for: $0, program: Self.zen, socketPath: "/tmp/c.sock")
        }
        setups.hold(setup)
        setup.start()
        await cli.begun(count)
        return setup
    }

    private func ask(_ target: String, hangup: ControlHangup = ControlHangup()) throws -> Answer {
        let answer = Answer()
        let token = try #require(cli.token(for: target))
        #expect(
            logins.ask("\(target)'s password: ", sshPID: 9, token: token, hangup: hangup) { answer.result = $0 })
        return answer
    }

    private func button(_ title: String) throws -> AppButton {
        try #require(window.card?.stops.compactMap { $0 as? AppButton }.first { $0.title == title })
    }

    private func reply(_ text: String) throws {
        let field = try #require(window.card?.stops.compactMap { $0 as? NSTextField }.first)
        field.stringValue = text
        try button("Continue").onTap()
    }

    private func end(_ targets: String...) {
        for target in targets { cli.finish(target, .failure(CancellationError())) }
    }

    @Test func aQuestion_movesToAnotherWindow_andTheRunCarriesOn() async throws {
        let setup = await add("box", run: 1)
        let onboarding = Window()
        setups.move(to: onboarding.host)
        let answer = try ask("box")
        let first = try #require(onboarding.card)

        setups.move(to: window.host)
        first.viewDidMoveToWindow()

        #expect(onboarding.closes == 1)
        #expect(window.presented.map(ObjectIdentifier.init) == [ObjectIdentifier(setup)])
        #expect(answer.result == nil, "moving answers nothing")
        #expect(cli.deadlines.first?.isCancelled == false)
        try reply("hunter2")
        #expect(answer.text == "hunter2")
        #expect(cli.calls.count == 1, "the running add is taken over, not started again")

        let added = AddedMachine(name: "box", target: "box")
        cli.finish("box", .success(added))
        await setup.nextChange()
        #expect(setup.state == .done(.added(added)))
        #expect(cli.abandoned.isEmpty)
    }

    @Test func aQuestionAskedWithNoWindow_waitsForOne() async throws {
        _ = await add("box", run: 1)
        let answer = try ask("box")

        setups.move(to: window.host)

        try reply("hunter2")
        #expect(answer.text == "hunter2")
        #expect(window.card == nil, "the card goes once its question is answered")
        end("box")
    }

    @Test func overlappingQuestions_takeTurns_andEachAnswerReachesItsOwnLogin() async throws {
        setups.move(to: window.host)
        let box = await add("box", run: 1)
        let air = await add("air", run: 2)
        let boxAnswer = try ask("box")
        let airAnswer = try ask("air")
        #expect(window.presented.map(ObjectIdentifier.init) == [ObjectIdentifier(box)])

        try reply("for box")
        #expect(boxAnswer.text == "for box")
        #expect(airAnswer.result == nil)
        #expect(window.presented.map(ObjectIdentifier.init) == [box, air].map(ObjectIdentifier.init))

        try reply("for air")
        #expect(airAnswer.text == "for air")
        #expect(boxAnswer.text == "for box")
        #expect(window.card == nil)
        end("box", "air")
    }

    @Test func aRefusedAnswer_asksAgain_behindTheQuestionsAlreadyWaiting() async throws {
        setups.move(to: window.host)
        let box = await add("box", run: 1)
        let air = await add("air", run: 2)
        _ = try ask("box")
        _ = try ask("air")

        try reply("wrong")
        let retry = try ask("box")
        try reply("for air")

        #expect(window.presented.map(ObjectIdentifier.init) == [box, air, box].map(ObjectIdentifier.init))
        try reply("right")
        #expect(retry.text == "right")
        end("box", "air")
    }

    @Test(arguments: ["Cancel", "Esc", "a click beside it"])
    func cancellingTheCard_stopsOnlyItsOwnSetup(_ way: String) async throws {
        setups.move(to: window.host)
        let box = await add("box", run: 1)
        let air = await add("air", run: 2)
        let boxAnswer = try ask("box")
        let airAnswer = try ask("air")

        switch way {
        case "Cancel": try button("Cancel").onTap()
        case "Esc": window.card?.cancel()
        default: window.card?.dismiss()
        }

        #expect(boxAnswer.isRefused)
        #expect(box.state == .idle)
        #expect(cli.deadlines.map(\.isCancelled) == [true, false])
        #expect(cli.abandoned.map(\.target) == ["box"])
        #expect(window.presented.last === air, "the next question takes its turn")
        #expect(window.card != nil)
        #expect(airAnswer.result == nil)
        try reply("for air")
        #expect(airAnswer.text == "for air")
        end("box", "air")
    }

    @Test func cancellingASetupInLine_leavesTheCardOnScreen() async throws {
        setups.move(to: window.host)
        _ = await add("box", run: 1)
        let air = await add("air", run: 2)
        let boxAnswer = try ask("box")
        let airAnswer = try ask("air")
        let card = window.card

        air.cancel()

        #expect(airAnswer.isRefused)
        #expect(window.card === card)
        #expect(window.closes == 0)
        try reply("for box")
        #expect(boxAnswer.text == "for box")
        #expect(window.presented.count == 1)
        end("box", "air")
    }

    @Test func aQuestionSSHStopsWaitingOn_leavesTheLine() async throws {
        setups.move(to: window.host)
        _ = await add("box", run: 1)
        _ = await add("air", run: 2)
        let hangup = ControlHangup()
        _ = try ask("box")
        let airAnswer = try ask("air", hangup: hangup)

        hangup.hangUp()

        #expect(airAnswer.isRefused)
        try reply("for box")
        #expect(window.card == nil)
        end("box", "air")
    }

    @Test func anInstallOffer_waitsItsTurn_andInstallsOnlyOnAYes() async throws {
        setups.move(to: window.host)
        _ = await add("box", run: 1)
        let air = await add("air", run: 2)
        let boxAnswer = try ask("box")
        cli.finish("air", .failure(Self.missing))
        await air.nextChange()
        #expect(air.state == Self.offer)
        #expect(window.presented.count == 1)

        try reply("for box")
        #expect(boxAnswer.text == "for box")
        #expect(window.presented.last === air)
        #expect(cli.calls.count == 2, "nothing installs before the yes")

        try button("Install").onTap()
        await cli.begun(3)
        #expect(
            cli.calls.last == .add(MachineAdd(target: "air", installs: true), token: cli.token(for: "air")))
        #expect(air.state == .running(.install))
        #expect(window.card == nil)
        end("box", "air")
    }

    @Test(arguments: ["Cancel", "Esc", "a click beside it"])
    func refusingAnInstall_letsItsTargetGo_andInstallsNothing(_ way: String) async throws {
        setups.move(to: window.host)
        let box = await add("box", run: 1)
        cli.finish("box", .failure(Self.missing))
        await box.nextChange()
        #expect(box.state == Self.offer)

        switch way {
        case "Cancel": try button("Cancel").onTap()
        case "Esc": window.card?.cancel()
        default: window.card?.dismiss()
        }

        #expect(box.state == .idle)
        #expect(cli.released == ["box"])
        #expect(cli.calls.count == 1)
        #expect(window.card == nil)
    }

    @Test func cancelDuringAnInstall_declinesTheQuestion_andTheInstallCarriesOn() async throws {
        setups.move(to: window.host)
        let box = await add("box", run: 1)
        cli.finish("box", .failure(Self.missing))
        await box.nextChange()
        #expect(box.state == Self.offer)
        try button("Install").onTap()
        await cli.begun(2)
        let answer = try ask("box")

        try button("Cancel").onTap()

        #expect(answer.isRefused)
        #expect(box.state == .running(.install))
        #expect(cli.deadlines.last?.isCancelled == false)
        #expect(window.card == nil)
        end("box")
    }

    @Test func aCardTheWindowTakesDown_keepsItsPlace_untilTheWindowIsFree() async throws {
        setups.move(to: window.host)
        _ = await add("box", run: 1)
        let air = await add("air", run: 2)
        let answer = try ask("box")

        window.openSomethingElse()
        air.cancel()

        #expect(answer.result == nil)
        #expect(cli.deadlines.first?.isCancelled == false)
        #expect(window.presented.count == 1, "another setup's news doesn't take the window back")
        window.isBusy = false
        setups.showNext()
        #expect(window.presented.count == 2)
        window.reportClosed(presentation: 0)
        setups.showNext()
        #expect(window.presented.count == 2, "the first card's late close says nothing about the second")
        try reply("hunter2")
        #expect(answer.text == "hunter2")
        end("box", "air")
    }

    @Test func aQuestionThatEndsAsItsCardLeaves_closesNothingElse() async throws {
        setups.move(to: window.host)
        _ = await add("box", run: 1)
        let hangup = ControlHangup()
        _ = try ask("box", hangup: hangup)

        window.openSomethingElse()
        hangup.hangUp()
        setups.move(to: nil)

        #expect(window.closes == 0, "whatever took the card's place stays")
        end("box")
    }

    @Test func aCardOnItsWayOut_leavesTheNextQuestionToTheNextCard() async throws {
        setups.move(to: window.host)
        _ = await add("box", run: 1)
        let token = try #require(cli.token(for: "box"))
        _ = logins.ask("Continue (yes/no)? ", sshPID: 9, token: token, hangup: ControlHangup()) { _ in }
        let leaving = try #require(window.card)
        try button("Continue").onTap()

        _ = try ask("box")

        #expect(window.card !== leaving)
        #expect(window.card?.stops.contains { $0 is NSTextField } == true)
        #expect(!leaving.stops.contains { $0 is NSTextField }, "it would take the keyboard from the new card")
        end("box")
    }

    @Test func aWindowThatCloses_givesUpTheCard_andNotTheSetup() async throws {
        let setup = await add("box", run: 1)
        let answer = try ask("box")
        var closes = 0
        let card = MachineSetupOverlay(answering: setup) { closes += 1 }

        card.windowWillTearDown()

        #expect(closes == 1)
        #expect(answer.result == nil)
        #expect(cli.deadlines.first?.isCancelled == false)
        end("box")
    }

    @Test func aSetupThatEndsWithNoWindow_keepsItsResult_andOneThatFailsCanBeTriedAgain() async throws {
        let box = await add("box", run: 1)
        let air = await add("air", run: 2)
        let added = AddedMachine(name: "box", target: "box", os: "linux", keepsRunningAfterLogout: false)
        cli.finish("box", .success(added))
        await box.nextChange()
        #expect(box.state == .done(.added(added)))
        cli.finish("air", .failure(MachineRefused(kind: "unreachable", message: "air is not answering")))
        await air.nextChange()
        #expect(air.state == .failed("air is not answering"))

        #expect(setups.setups.map(\.state) == [box, air].map(\.state), "what box still needs is there to read")
        setups.release(box)
        #expect(setups.setups.map(ObjectIdentifier.init) == [ObjectIdentifier(air)])

        air.start()
        await cli.begun(3)
        setups.move(to: window.host)
        let answer = try ask("air")
        try reply("hunter2")
        #expect(answer.text == "hunter2")
        end("air")
    }

    @Test func aReleasedSetup_leavesTheLine_andItsLaterQuestionsNeverShow() async throws {
        setups.move(to: window.host)
        let box = await add("box", run: 1)
        let air = await add("air", run: 2)
        _ = try ask("box")
        _ = try ask("air")

        setups.release(box)
        #expect(window.presented.last === air)
        try reply("for air")
        _ = try ask("box")

        #expect(window.card == nil)
        #expect(window.presented.count == 2)
        end("box", "air")
    }

    @Test func aCardForASetupStartedElsewhere_namesItsTarget() {
        let add = MachineSetup.Job.add(target: "me@box", name: "box")
        #expect(MachineSetupDisplay.title(of: add) == "Add Machine")
        #expect(MachineSetupDisplay.title(of: add, namingTarget: true) == "Add me@box")
        #expect(MachineSetupDisplay.title(of: .logIn(machine: "air"), namingTarget: true) == "Log In to air")
    }
}
