import Testing
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct CloseWarningCopyTests {
    private func message(
        closing subject: CloseSubject, naming names: [String], alsoClosing closed: [String] = [],
        closingOtherWindows others: UInt32 = 0
    ) -> String {
        closeWarningText(
            consequences: CloseConsequences(
                subject: subject, stops: names, alsoCloses: closed, otherWindows: others)
        ).message
    }

    @Test func namesTheProgramAPaneDrawerOrFloatStops() {
        #expect(message(closing: .pane(running: "vim"), naming: []) == "Closing this pane will stop vim.")
        #expect(
            message(closing: .drawer(running: "npm"), naming: []) == "Closing this drawer will stop npm.")
        #expect(
            message(closing: .float(running: "htop"), naming: []) == "Closing this float will stop htop.")
    }

    @Test func fallsBackToTheProcessWithoutAProgramName() {
        #expect(
            message(closing: .pane(running: nil), naming: [])
                == "Closing this pane will stop the process running in it.")
        #expect(
            message(closing: .drawer(running: nil), naming: [])
                == "Closing this drawer will stop the process running in it.")
        #expect(
            message(closing: .float(running: nil), naming: [])
                == "Closing this float will stop the process running in it.")
    }

    @Test func listsWhatElseStopsAfterANamedProgram() {
        #expect(
            message(closing: .pane(running: "vim"), naming: ["review"])
                == "Closing this pane will stop vim. It also stops review.")
        #expect(
            message(closing: .pane(running: nil), naming: ["review"])
                == "Closing this pane will stop the process running in it, including review.")
    }

    @Test func namesEachRunningThingOnce() {
        #expect(
            message(closing: .lastPane(running: true), naming: ["vim", "vim", "npm"])
                == "Closing this pane will close the window and stop everything running in it, including vim and npm.")
    }

    @Test func theOtherTabsAreNamedTogether() {
        #expect(
            message(closing: .otherTabs(running: true), naming: ["api", "logs"])
                == "Closing the other tabs will stop everything running in them, including api and logs.")
        #expect(
            message(closing: .otherTabs(running: false), naming: [], alsoClosing: ["preview"])
                == "Closing the other tabs will also close preview.")
        #expect(
            message(closing: .otherTabsAndWindow(running: true), naming: ["api"])
                == "Closing the other tabs will close the window and stop everything running in it, including api.")
    }

    @Test func idleSubjectsNameCascadedPanesWithoutClaimingAProcessStops() {
        #expect(
            message(closing: .idlePane, naming: [], alsoClosing: ["preview"])
                == "Closing this pane will also close preview.")
        #expect(
            message(closing: .idlePane, naming: [], alsoClosing: ["spec", "preview"])
                == "Closing this pane will also close spec and preview.")
        #expect(
            message(closing: .idleDrawer, naming: [], alsoClosing: ["preview"])
                == "Closing this drawer will also close preview.")
        #expect(
            message(closing: .idleFloat, naming: [], alsoClosing: ["preview"])
                == "Closing this float will also close preview.")
        #expect(
            message(closing: .tab(running: false), naming: [], alsoClosing: ["preview"])
                == "Closing this tab will also close preview.")
        #expect(
            message(closing: .workspace(name: "zen-term", running: false), naming: [], alsoClosing: ["preview"])
                == "Closing zen-term will also close preview.")
        #expect(
            message(closing: .window(running: false), naming: [], alsoClosing: ["preview"])
                == "Closing this window will also close preview.")
    }

    @Test func busySubjectsCombineStoppedProgramAndCascadedPanes() {
        #expect(
            message(closing: .pane(running: "vim"), naming: [], alsoClosing: ["preview"])
                == "Closing this pane will stop vim. It also closes preview.")
        #expect(
            message(closing: .pane(running: "vim"), naming: ["review"], alsoClosing: ["preview"])
                == "Closing this pane will stop vim. It also stops review and closes preview.")
        #expect(
            message(closing: .pane(running: nil), naming: [], alsoClosing: ["preview"])
                == "Closing this pane will stop the process running in it. It also closes preview.")
        #expect(
            message(closing: .drawer(running: "npm"), naming: [], alsoClosing: ["spec", "preview"])
                == "Closing this drawer will stop npm. It also closes spec and preview.")
        #expect(
            message(closing: .tab(running: true), naming: ["claude"], alsoClosing: ["preview"])
                == "Closing this tab will stop everything running in it, including claude. It also closes preview.")
    }

    @Test func idleSubjectsStopRunningChildrenAndCloseIdleChildren() {
        #expect(
            message(closing: .idlePane, naming: ["review"], alsoClosing: [])
                == "Closing this pane will stop review.")
        #expect(
            message(closing: .idlePane, naming: ["review"], alsoClosing: ["preview"])
                == "Closing this pane will stop review. It also closes preview.")
        #expect(
            message(closing: .idlePane, naming: ["preview"], alsoClosing: ["preview", "preview"])
                == "Closing this pane will stop preview. It also closes preview.")
    }

    @Test func cascadedPanesCombineWithOtherClosedWindows() {
        #expect(
            message(
                closing: .window(running: false), naming: [], alsoClosing: ["preview"], closingOtherWindows: 1)
                == "Closing this window will also close preview and another window.")
        #expect(
            message(
                closing: .lastPane(running: false), naming: [], alsoClosing: ["preview"], closingOtherWindows: 2)
                == "Closing this pane will close the window. It also closes preview and 2 other windows.")
    }

    @Test @MainActor func paneNamePrefersExplicitNameOverDrawerEdge() {
        let namedDrawer = PaneHandle(
            token: 1, content: .terminal(RecordingSurface()), location: .drawer(.right),
            record: PaneRecord(name: "tracker"))
        let unnamedDrawer = PaneHandle(
            token: 2, content: .terminal(RecordingSurface()), location: .drawer(.bottom))

        #expect(CloseWarning.paneName(namedDrawer) == "tracker")
        #expect(CloseWarning.paneName(unnamedDrawer) == "the bottom drawer")
    }
}
