import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct MachineOpeningsTests {
    @Test func aSecondPress_isRefusedUntilTheMachineAnswers() {
        var openings = MachineOpenings()

        let began1 = openings.begin(on: "desk")
        #expect(began1)
        let began2 = openings.begin(on: "desk")
        #expect(!began2)
        let began3 = openings.begin(on: "studio")
        #expect(began3)
        #expect(openings.state(on: "desk", needsUpdate: false) == .opening)

        openings.end(on: "desk")

        #expect(openings.state(on: "desk", needsUpdate: false) == .ready)
        #expect(openings.state(on: "studio", needsUpdate: false) == .opening)
        let began4 = openings.begin(on: "desk")
        #expect(began4)
    }

    @Test func aFailure_staysWithItsMachine_andARetryClearsIt() {
        var openings = MachineOpenings()
        _ = openings.begin(on: "desk")
        openings.end(on: "desk")
        openings.fail(on: "desk", because: "desk isn't connected.")

        let failed = openings.state(on: "desk", needsUpdate: false)
        #expect(failed.message(on: "desk") == "desk isn't connected.")
        #expect(failed.buttonTitle == "Retry")
        #expect(openings.state(on: "studio", needsUpdate: false) == .ready)

        let began5 = openings.begin(on: "desk")
        #expect(began5)
        openings.end(on: "desk")
        #expect(openings.state(on: "desk", needsUpdate: false) == .ready)
    }

    @Test func aMachineANewerAppManages_offersNoButton() {
        let state = MachineOpenings().state(on: "desk", needsUpdate: true)

        #expect(state.buttonTitle == nil)
        #expect(state.message(on: "desk") == "Update ZenTerm to open workspaces on desk.")
    }

    @Test func commandsThatNeedAPaneTabOrWorkspace_areOffOnAnEmptyMachine() {
        let off: [ReservedChord] = [
            .splitVertical, .closePane, .closeTab, .closeWorkspace, .renameWorkspace, .toggleBottomDrawer,
            .toggleToolFloat("lazygit"), .moveTabTo,
        ]
        let on: [ReservedChord] = [
            .newTab, .newWorkspace, .navLeft, .navRight, .toggleRepoPicker, .toggleCommandPalette, .openSettings,
            .selectMachine(1),
        ]

        #expect(off.filter(\.worksOnEmptyMachine) == [])
        #expect(on.filter { !$0.worksOnEmptyMachine } == [])
    }

    @Test func aFloatOverAnEmptyMachine_takesItsOwnCommands_andNoOtherTools() {
        #expect(ReservedChord.closePane.acts(onShownFloat: "lazygit"))
        #expect(ReservedChord.toggleSearch.acts(onShownFloat: "lazygit"))
        #expect(ReservedChord.toggleToolFloat("lazygit").acts(onShownFloat: "lazygit"))
        #expect(!ReservedChord.toggleToolFloat("btop").acts(onShownFloat: "lazygit"))
        #expect(!ReservedChord.closeWorkspace.acts(onShownFloat: "lazygit"))
        #expect(!ReservedChord.dockFloat.acts(onShownFloat: "lazygit"))
    }
}
