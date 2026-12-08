import ControlProtocol
import Foundation
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

// How the chip, the header, `pane.list` and `pane.wait` read the foreground a pane's terminal reports.
@Suite(.leakChecked)
@MainActor
struct ForegroundNamingTests {
    private func surface(_ foreground: ForegroundProgram?) -> RecordingSurface {
        let surface = RecordingSurface()
        surface.foreground = foreground
        return surface
    }

    @Test func theChipNamesAProgramAScriptOrTheShell() {
        #expect(ProcessIcon.running(in: surface(.job("nvim", "30"))).name == "Neovim")
        #expect(ProcessIcon.running(in: surface(.job("/bin/bash", "/opt/homebrew/bin/brew"))).name == "Homebrew")
        #expect(ProcessIcon.running(in: surface(.job("fooctl", "30"))) == .shell, "an unknown program")
        #expect(ProcessIcon.running(in: surface(nil)) == .shell, "back at the prompt")
        #expect(ProcessIcon.running(in: surface(ForegroundProgram(pid: 1, name: "launchd"))) == .shell)
    }

    @Test func theHeaderNamesTheProgram_orTheShellWithNone() {
        #expect(PaneIdentity.running(in: surface(.job("sleep", "60"))).name == "sleep")
        #expect(PaneIdentity.running(in: surface(nil)).name == "shell")
    }

    @Test func theListingNamesWhatTheProgramRanAs_elseItsOSName() {
        let probe = ForegroundProgram(pid: 99_999, name: "sleep", argv: ["-zen-probe", "30"])
        #expect(
            WindowController.processListing(of: surface(probe))
                == ListResult.Process(pid: 99_999, program: "zen-probe"))
        #expect(
            WindowController.processListing(of: surface(ForegroundProgram(pid: 7, name: "sudo")))
                == ListResult.Process(pid: 7, program: "sudo"))
        #expect(WindowController.processListing(of: surface(nil)) == nil)
    }

    @Test func aToolFloatsLaunchShell_readsAsItsCommand_untilAPromptIsInFront() {
        let float = ToolFloat(
            id: "probe", order: 1, title: "Probe", icon: "hammer", command: "lazygit --path .", dir: nil,
            widthFraction: 0.6, heightFraction: 0.6, requiresGitRepo: false, persist: .window,
            toggle: Chord(command: true, control: true, key: "p"))
        let launching = surface(.job("zsh", "-l", "-i", "-c", "lazygit --path ."))

        #expect(ToolFloatController.launchingProgram(float, launching).name == "Git")
        #expect(ToolFloatController.launchingProgram(float, surface(.job("zsh"))) == .shell)
    }

    @Test func aJobGivingTheForegroundBackToTheShell_answersExited_withoutShellIntegration() throws {
        let clock = ManualClock()
        let pane = surface(.shell)
        let listed = ListResult.Pane(token: 1, drawer: nil, title: "", cwd: nil, busy: false, agent: nil)
        var answer: PaneWait.Answer?
        let watched = PaneWait.Watched(
            token: 1, surfaceID: SurfaceID(raw: 1), surface: pane, readsForeground: true, closesOnExit: false,
            pane: { listed }, exit: { nil }, awaitsQueuedTask: { false })
        let wait = try #require(PaneWait(watched, caller: nil, output: nil) { answer = $0 })
        wait.start(timeout: nil, clock: clock)

        pane.foreground = .job("sleep", "30")
        clock.advance(by: PaneWait.checkInterval * 2)
        #expect(answer == nil, "a job starting is not an exit")
        pane.foreground = .shell
        clock.advance(by: PaneWait.checkInterval * 2)

        #expect(answer?.reason == .exited)
        #expect(answer?.exitCode == nil)
    }
}
