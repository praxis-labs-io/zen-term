import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
@Suite(.leakChecked)
struct AddMachineDisplayTests {
    private typealias Display = AddMachineDisplay

    @Test func addWaitsForATarget() {
        #expect(!Display.of(.idle, target: "").primaryEnabled)
        #expect(Display.of(.idle, target: "me@box").primaryEnabled)
        #expect(Display.of(.idle, target: "me@box").editsFields)
    }

    @Test func eachStepSaysWhatIsRunning_andLocksTheForm() {
        let logIn = Display.of(.running(.logIn), target: "me@box")
        #expect(logIn.line == .progress("Reaching me@box…"))
        #expect(!logIn.editsFields && !logIn.primaryEnabled)
        #expect(
            Display.of(.running(.install), target: "me@box").line == .progress("Installing ZenTerm Server on me@box…"))
    }

    @Test func aHostKey_isTrusted_andShowsItsFingerprint() {
        let question = MachineLoginQuestion(
            prompt: .hostKey(type: "ED25519", fingerprint: "SHA256:abcd"), isRetry: false)
        let display = Display.of(.asking(question, during: .logIn), target: "box")

        #expect(display.line == .message("New ED25519 host key", .muted))
        #expect(display.fingerprint == MachineLoginPrompt.fingerprintLines("SHA256:abcd"))
        #expect(display.primary == .trust && display.primary.title == "Trust")
        #expect(display.primaryEnabled && !display.asksSecret)
    }

    @Test func aSecret_asksForAnAnswer_andARetrySaysTheLastOneFailed() {
        let asked = MachineLoginQuestion(prompt: .secret(headline: "Enter your password"), isRetry: false)
        let again = MachineLoginQuestion(prompt: .secret(headline: "Enter your password"), isRetry: true)

        let first = Display.of(.asking(asked, during: .logIn), target: "box")
        #expect(first.asksSecret && first.primary == .answer && first.primary.title == "Continue")
        #expect(first.line == .message("Enter your password", .muted))
        #expect(Display.of(.asking(again, during: .logIn), target: "box").line == .message(Display.retry, .destructive))
    }

    @Test func anotherYesNo_continues() {
        let question = MachineLoginQuestion(prompt: .confirm(question: "Continue (yes/no)?"), isRetry: false)
        #expect(Display.of(.asking(question, during: .logIn), target: "box").primary == .proceed)
    }

    @Test func aFailure_namesTheTarget_andReopensTheForm() {
        let display = Display.of(.failed("the connection timed out"), target: "me@box")
        #expect(display.line == .message("Couldn't add me@box: the connection timed out", .destructive))
        #expect(display.editsFields && display.primaryEnabled)
    }

    @Test func anAddedMachineThatNeedsNothing_closesTheCard() {
        let box = AddedMachine(name: "box", target: "box", os: "linux", keepsRunningAfterLogout: true)
        #expect(Display.of(.done(.added(box)), target: "box").closes)
    }

    @Test func anAddedMachine_saysWhatItStillNeeds_andOffersDone() {
        let linux = AddedMachine(
            name: "box", target: "box", os: "linux", keepsRunningAfterLogout: false, lingerUser: "me")
        let mac = AddedMachine(name: "air", target: "air", os: "macos")

        let lingers = Display.of(.done(.added(linux)), target: "box")
        #expect(!lingers.closes && !lingers.offersCancel)
        #expect(lingers.primary == .done && lingers.primaryEnabled)
        #expect(lingers.line == .message("Added box.", .muted))
        #expect(lingers.lingerCommand == "sudo loginctl enable-linger -- me")
        #expect(lingers.lingerNote?.hasPrefix("box stops its programs when you log out.") == true)
        #expect(lingers.folderNote == nil)

        let asks = Display.of(.done(.added(mac)), target: "air")
        #expect(!asks.closes && asks.lingerCommand == nil)
        #expect(asks.folderNote?.hasPrefix("macOS asks on air's own screen") == true)
    }

    @Test func aTypedTarget_isCheckedBeforeAnythingRuns() {
        let taken: Set<String> = ["me@box"]
        #expect(AddMachineOverlay.targetProblem("", taken: taken) == "Enter a target.")
        #expect(AddMachineOverlay.targetProblem("me @box", taken: taken) == "Can't contain spaces.")
        #expect(AddMachineOverlay.targetProblem("-oProxyCommand=x", taken: taken) == "Can't start with -.")
        #expect(AddMachineOverlay.targetProblem("me@box", taken: taken) == "Already added.")
        #expect(AddMachineOverlay.targetProblem("me@air", taken: taken) == nil)
    }
}
