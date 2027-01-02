import ControlProtocol
import Foundation
import TerminalKit
import Testing
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

// How the chip, the header, `pane.list` and `pane.wait` read the foreground a pane's terminal reports.
@Suite(.leakChecked)
@MainActor
struct ForegroundNamingTests {
    private let project = URL(fileURLWithPath: HomeFolder.path).appendingPathComponent("dev/zen-term")

    private func toolFloat(_ command: String) -> ToolFloat {
        ToolFloat(
            id: "probe", order: 1, title: "Probe", icon: "hammer", command: command, dir: nil,
            widthFraction: 0.6, heightFraction: 0.6, requiresGitRepo: false, persist: .window,
            toggle: KeyChord(command: true, control: true, key: "p"))
    }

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
        let node = surface(.job("node", "/usr/lib/gemini/index.js"))
        let gemini = RunningProgram(in: node, agent: "gemini")

        let content = PaneHeader.Content(named: nil, running: gemini, on: node, directory: project)

        #expect(content.process == ProcessIcon.forAgent("gemini"))
        #expect(content.name == "gemini")
        #expect(content.path == "~/dev/zen-term")
    }

    @Test func theHeaderReadsTheFolderInTheTitleBehindSSH_andItsOwnAgainAfter() {
        let pane = surface(.job("ssh", "devbox"))
        let header = {
            PaneHeader.Content(named: nil, running: RunningProgram(in: pane), on: pane, directory: project)
        }

        pane.title = "ada@devbox:~/web"
        #expect(header().path == "~/web")
        pane.title = "ssh devbox"
        #expect(header().path == nil)
        pane.foreground = nil
        #expect(header().path == "~/dev/zen-term")
    }

    @Test func aToolFloatWithACommandShowsNoFolder_evenBehindSSH() {
        let pane = surface(.job("ssh", "devbox"))
        pane.title = "ada@devbox:~/web"
        pane.currentDirectory = project

        let content = toolFloat("ssh devbox").header(running: RunningProgram(in: pane), on: pane)

        #expect(content.name == "Probe")
        #expect(content.path == nil)
        #expect(toolFloat("").header(running: RunningProgram(in: pane), on: pane).path == "~/web")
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
        let float = toolFloat("lazygit --path .")
        let launching = surface(.job("zsh", "-l", "-i", "-c", "lazygit --path ."))

        #expect(float.launchingProgram(launching).name == "Git")
        #expect(float.launchingProgram(surface(.job("zsh"))) == .shell)
    }
}
