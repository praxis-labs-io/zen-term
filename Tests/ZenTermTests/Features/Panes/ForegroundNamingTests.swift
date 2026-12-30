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
        #expect(RunningProgram(in: surface(.job("sleep", "60"))).name == "sleep")
        #expect(RunningProgram(in: surface(nil)).name == "shell")
    }

    @Test func theHeaderPairsTheAgentsIconWithItsName_andTheFolderUnderHome() {
        let gemini = RunningProgram(in: surface(.job("node", "/usr/lib/gemini/index.js")), agent: "gemini")
        let project = URL(fileURLWithPath: HomeFolder.path).appendingPathComponent("dev/zen-term")

        let content = PaneHeader.Content(named: nil, running: gemini, directory: project)

        #expect(content.process == ProcessIcon.forAgent("gemini"))
        #expect(content.name == "gemini")
        #expect(content.path == "~/dev/zen-term")
    }

    @Test func theListingNamesWhatTheProgramRanAs_elseItsOSName() {
        let probe = ForegroundProgram(pid: 99_999, name: "sleep", argv: ["-zen-probe", "30"])
        #expect(
            ListResult.process(of: surface(probe))
                == ListResult.Process(pid: 99_999, program: "zen-probe"))
        #expect(
            ListResult.process(of: surface(ForegroundProgram(pid: 7, name: "sudo")))
                == ListResult.Process(pid: 7, program: "sudo"))
        #expect(ListResult.process(of: surface(nil)) == nil)
    }

    @Test func aToolFloatsLaunchShell_readsAsItsCommand_untilAPromptIsInFront() {
        let float = ToolFloat(
            id: "probe", order: 1, title: "Probe", icon: "hammer", command: "lazygit --path .", dir: nil,
            widthFraction: 0.6, heightFraction: 0.6, requiresGitRepo: false, persist: .window,
            toggle: Chord(command: true, control: true, key: "p"))
        let launching = surface(.job("zsh", "-l", "-i", "-c", "lazygit --path ."))

        #expect(float.launchingProgram(launching).name == "Git")
        #expect(float.launchingProgram(surface(.job("zsh"))) == .shell)
    }
}
