import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
@Suite(.leakChecked)
struct MachineSetupDisplayTests {
    private typealias Display = MachineSetupDisplay

    @Test func addWaitsForATarget() {
        #expect(!Display.of(.idle, job: .add(target: "", name: nil)).primaryEnabled)
        #expect(Display.of(.idle, job: .add(target: "me@box", name: nil)).primaryEnabled)
        #expect(Display.of(.idle, job: .add(target: "me@box", name: nil)).editsFields)
    }

    @Test func eachStepSaysWhatIsRunning_andLocksTheForm() {
        let logIn = Display.of(.running(.logIn), job: .add(target: "me@box", name: nil))
        #expect(logIn.line == .progress("Reaching me@box…"))
        #expect(!logIn.editsFields && !logIn.primaryEnabled)
        #expect(
            Display.of(.running(.install), job: .add(target: "me@box", name: nil)).line
                == .progress("Installing ZenTerm Server on me@box…"))
    }

    @Test func aHostKey_isTrusted_andShowsItsFingerprint() {
        let question = MachineLoginQuestion(
            prompt: .hostKey(type: "ED25519", fingerprint: "SHA256:abcd"), isRetry: false)
        let display = Display.of(.asking(question, during: .logIn), job: .add(target: "box", name: nil))

        #expect(display.line == .message("New ED25519 host key", .muted))
        #expect(display.fingerprint == MachineLoginPrompt.fingerprintLines("SHA256:abcd"))
        #expect(display.primary == .trust && display.primary.title == "Trust" && !display.primary.takesReturn)
        #expect(display.primaryEnabled && !display.asksSecret)
    }

    @Test func aSecret_asksForAnAnswer_andARetrySaysTheLastOneFailed() {
        let asked = MachineLoginQuestion(prompt: .secret(headline: "Enter your password"), isRetry: false)
        let again = MachineLoginQuestion(prompt: .secret(headline: "Enter your password"), isRetry: true)

        let first = Display.of(.asking(asked, during: .logIn), job: .add(target: "box", name: nil))
        #expect(first.asksSecret && first.primary == .answer && first.primary.title == "Continue")
        #expect(first.line == .message("Enter your password", .muted))
        #expect(
            Display.of(.asking(again, during: .logIn), job: .add(target: "box", name: nil)).line
                == .message(Display.retry, .destructive))
    }

    @Test func anotherYesNo_continues() {
        let question = MachineLoginQuestion(prompt: .confirm(question: "Continue (yes/no)?"), isRetry: false)
        #expect(Display.of(.asking(question, during: .logIn), job: .add(target: "box", name: nil)).primary == .proceed)
    }

    @Test func anInlineInstallStaysAvailableWithoutMakingReturnConsent() {
        let missing = MachineRefused(kind: "hc_missing", message: "Missing server")
        let jobs: [MachineSetup.Job] = [.add(target: "air", name: nil), .logIn(machine: "air")]
        for job in jobs {
            let offer = Display.of(.offeringInstall(missing), job: job, inline: true)
            #expect(offer.primary.title == "Install")
            #expect(offer.primaryEnabled && !offer.primary.takesReturn)
            #expect(!offer.editsFields)
            #expect(offer.line != .none)
            #expect(!Display.of(.offeringInstall(missing), job: job).primaryEnabled)
        }
    }

    @Test func aFailure_namesTheTarget_andReopensTheForm() {
        let display = Display.of(.failed("the connection timed out"), job: .add(target: "me@box", name: nil))
        #expect(display.line == .message("Couldn't add me@box: the connection timed out", .destructive))
        #expect(display.editsFields && display.primaryEnabled)
    }

    @Test func anAddedMachineThatNeedsNothing_closesTheCard() {
        let box = AddedMachine(name: "box", target: "box", os: "linux", keepsRunningAfterLogout: true)
        #expect(Display.of(.done(.added(box)), job: .add(target: "box", name: nil)).closes)
    }

    @Test func anAddedMachine_saysWhatItStillNeeds_andOffersDone() {
        let linux = AddedMachine(
            name: "box", target: "box", os: "linux", keepsRunningAfterLogout: false, lingerUser: "me")
        let mac = AddedMachine(name: "air", target: "air", os: "macos")

        let lingers = Display.of(.done(.added(linux)), job: .add(target: "box", name: nil))
        #expect(!lingers.closes && !lingers.offersCancel)
        #expect(lingers.primary == .done && lingers.primaryEnabled)
        #expect(lingers.line == .message("Added box.", .muted))
        #expect(lingers.lingerCommand == "sudo loginctl enable-linger -- me")
        #expect(lingers.lingerNote?.hasPrefix("box stops its programs when you log out.") == true)
        #expect(lingers.folderNote == nil)

        let asks = Display.of(.done(.added(mac)), job: .add(target: "air", name: nil))
        #expect(!asks.closes && asks.lingerCommand == nil)
        #expect(asks.folderNote?.hasPrefix("macOS asks on air's own screen") == true)
    }

    @Test func logInAndUpdate_sayTheirOwnStepsAndFailures_andCloseWhenDone() {
        let logIn = MachineSetup.Job.logIn(machine: "air")
        let update = MachineSetup.Job.update(machine: "air")

        #expect(Display.title(of: logIn) == "Log In to air")
        #expect(Display.title(of: .add(target: "", name: nil)) == "Add Machine")
        #expect(Display.of(.running(.logIn), job: logIn).line == .progress("Logging in to air…"))
        #expect(
            Display.of(.running(.update), job: update).line == .progress("Updating air. Its programs keep running."))
        let failed = Display.of(.failed("timed out"), job: logIn)
        #expect(failed.line == .message("Couldn't log in to air: timed out", .destructive))
        #expect(failed.primary == .start("Log In") && failed.primaryEnabled)
        #expect(Display.of(.done(.loggedIn), job: logIn).closes)
        #expect(Display.of(.done(.updated), job: update).closes)
    }

    @Test func aLoginOrConnect_canBeCancelled_butAnInstallOrUpdateCannot() {
        let job = MachineSetup.Job.add(target: "box", name: nil)
        let question = MachineLoginQuestion(prompt: .confirm(question: "Continue (yes/no)?"), isRetry: false)
        #expect(Display.of(.running(.logIn), job: job).cancelEnabled)
        #expect(!Display.of(.running(.install), job: job).cancelEnabled)
        #expect(!Display.of(.running(.update), job: .update(machine: "box")).cancelEnabled)
        #expect(Display.of(.asking(question, during: .logIn), job: job).cancelEnabled)
        #expect(!Display.of(.asking(question, during: .logIn), job: job).primary.takesReturn)
    }

    @Test func machineNamesAcceptCapitalsButNotReservedAddressesOrInvalidServerNames() {
        for name in ["", "Desk", "Desk_1.local", "T7a", String(repeating: "A", count: 32)] {
            #expect(MachineSetupOverlay.nameProblem(name) == nil)
        }
        for name in ["T7", "t14yy", "-desk", "my desk", String(repeating: "a", count: 33)] {
            #expect(MachineSetupOverlay.nameProblem(name) != nil)
        }
    }

    @Test func checkPortsWithoutMistakingIPv6ForAPort() {
        for target in ["server:99999", "server:0", "ssh://me@host:65536", "[::1]:99999"] {
            #expect(MachineSetupOverlay.targetProblem(target, taken: []) == "Enter a port between 1 and 65535.")
        }
        for target in ["server:", "server:abc", "ssh://me@box:ab"] {
            #expect(MachineSetupOverlay.targetProblem(target, taken: []) == "The port must be a number.")
        }
        for target in ["user@", "user@:22", "ssh://user@"] {
            #expect(MachineSetupOverlay.targetProblem(target, taken: []) == "Enter a hostname after @.")
        }
        for target in ["host:65535", "ssh://box:22", "user@::1", "me@[::1]:22", "2001:db8::1"] {
            #expect(MachineSetupOverlay.targetProblem(target, taken: []) == nil)
        }
    }

    @Test func aTypedTarget_isCheckedBeforeAnythingRuns() {
        let taken: Set<String> = ["me@box"]
        #expect(MachineSetupOverlay.targetProblem("", taken: taken) == "Enter a target.")
        #expect(MachineSetupOverlay.targetProblem("me @box", taken: taken) == "Can't contain spaces.")
        #expect(MachineSetupOverlay.targetProblem("-oProxyCommand=x", taken: taken) == "Can't start with -.")
        #expect(MachineSetupOverlay.targetProblem("me@box", taken: taken) == "Already added.")
        #expect(MachineSetupOverlay.targetProblem("me@air", taken: taken) == nil)
    }

    @Test func aTargetWithAPort_isAlreadyAdded_inTheFormTheServerStores() {
        let taken: Set<String> = ["ssh://me@box:2222"]
        #expect(MachineSetupOverlay.targetProblem("me@box:2222", taken: taken) == "Already added.")
        #expect(MachineSetupOverlay.targetProblem("me@box:2200", taken: taken) == nil)
    }
}
