import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct CloseWarningCopyTests {
    @Test func namesTheProgramAPaneDrawerOrFloatStops() {
        #expect(CloseWarning.message(closing: .pane(running: "vim"), naming: []) == "Closing this pane will stop vim.")
        #expect(
            CloseWarning.message(closing: .drawer(running: "npm"), naming: []) == "Closing this drawer will stop npm.")
        #expect(
            CloseWarning.message(closing: .float(running: "htop"), naming: []) == "Closing this float will stop htop.")
    }

    @Test func fallsBackToTheProcessWithoutAProgramName() {
        #expect(
            CloseWarning.message(closing: .pane(running: nil), naming: [])
                == "Closing this pane will stop the process running in it.")
        #expect(
            CloseWarning.message(closing: .drawer(running: nil), naming: [])
                == "Closing this drawer will stop the process running in it.")
        #expect(
            CloseWarning.message(closing: .float(running: nil), naming: [])
                == "Closing this float will stop the process running in it.")
    }

    @Test func listsWhatElseStopsAfterANamedProgram() {
        #expect(
            CloseWarning.message(closing: .pane(running: "vim"), naming: ["review"])
                == "Closing this pane will stop vim. It also stops review.")
        #expect(
            CloseWarning.message(closing: .pane(running: nil), naming: ["review"])
                == "Closing this pane will stop the process running in it, including review.")
    }

    @Test func namesEachRunningThingOnce() {
        #expect(
            CloseWarning.message(closing: .lastPane(running: true), naming: ["vim", "vim", "npm"])
                == "Closing this pane will close the window and stop everything running in it, including vim and npm.")
    }
}
