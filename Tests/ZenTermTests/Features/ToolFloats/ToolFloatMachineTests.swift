import AppKit
import ServerKit
import TerminalKit
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .serialized)
@MainActor
final class ToolFloatMachineTests {
    private static let air = ShellMachine.machine(
        "air", MachineFacts(home: "/Users/drew", shell: ["/bin/zsh"], integration: nil))
    private static let lookup = ["/bin/zsh", "-l", "-i", "-c", "command -v lazygit"]
    private static let cshLogin = """
        set loginsh
        if ( -r /etc/csh.cshrc ) source /etc/csh.cshrc
        if ( -r /etc/csh.login ) source /etc/csh.login
        if ( $?tcsh && -r ~/.tcshrc ) then
        source ~/.tcshrc
        else if ( -r ~/.cshrc ) then
        source ~/.cshrc
        endif
        if ( -r ~/.login ) source ~/.login

        """

    private let root = NSView(frame: NSRect(x: 0, y: 0, width: 1200, height: 700))
    private var folder = URL(fileURLWithPath: "/Users/drew/code/app", isDirectory: true)
    private let runner = FakeRunner.install()
    private var machine = ToolFloatMachineTests.air
    private var spawned: [RecordingSurface] = []
    private var started: [(tool: String, config: TerminalSurfaceConfig)] = []
    private var missing: [ToastContent] = []
    private var serves = true
    private var floats: ToolFloatController!

    init() {
        floats = ToolFloatController(
            presentOverlay: { [weak self] card in
                guard let self else { return }
                card.frame = root.bounds
                root.addSubview(card)
            },
            sessionCWD: { [weak self] in self?.folder },
            sessionMachine: { [weak self] in self?.machine ?? .thisMac },
            servesSurface: { [weak self] _ in self?.serves ?? false },
            yieldFocus: {}, restoreFocus: {},
            makeSurface: { [weak self] in
                let surface = RecordingSurface()
                self?.spawned.append(surface)
                return surface
            },
            startShell: { [weak self] tool, surface, _, config, served in
                if served {
                    self?.started.append((tool, config))
                } else {
                    surface.start(config)
                }
            },
            probeRepo: {
                $2(.notARepo)
                return .init()
            })
        floats.onToolMissing = { [weak self] in self?.missing.append($0) }
    }

    isolated deinit {
        floats.shutdown(by: .agent)
        MachineCommand.runOverrideForTesting = nil
    }

    private func lazygit(
        persist: ToolFloat.Persistence = .window, command: String = "lazygit --debug", dir: URL? = nil,
        git: Bool = false
    ) -> ToolFloat {
        ToolFloat(
            id: "lazygit", order: 1, title: "Lazygit", icon: "arrow.triangle.branch", command: command,
            dir: dir, widthFraction: 0.8, heightFraction: 0.8, requiresGitRepo: git, persist: persist,
            toggle: Chord(command: true, shift: true, key: "g"))
    }

    @Test func scratch_startsOnTheWorkspacesMachine_inItsFolder_labeledAsScratch() throws {
        floats.toggle(.scratch)

        let start = try #require(started.first)
        #expect(start.tool == ServerLabel.scratchTool)
        #expect(start.config.machine == "air")
        #expect(start.config.workingDirectory == folder)
        #expect(start.config.command == "/bin/zsh")
        #expect(runner.ran.isEmpty, "Scratch is a shell, which needs no check")
    }

    @Test func aToolFloat_checksItsCommandOnTheMachine_thenStartsThereThroughTheServer() async throws {
        runner.reply(Self.lookup, "/opt/homebrew/bin/lazygit")

        floats.toggle(lazygit())

        await waitUntil("the float to start") { !self.started.isEmpty }
        #expect(runner.ran == [Ran(machine: .remote("air"), argv: Self.lookup, folder: folder)])
        let start = try #require(started.first)
        #expect(start.tool == "lazygit")
        #expect(start.config.machine == "air")
        #expect(start.config.workingDirectory == folder)
        #expect(start.config.command == "/bin/zsh")
        #expect(start.config.args == ["-l", "-i", "-c", "lazygit --debug"])
        #expect(spawned.first?.startCount == 0, "a float on another machine started on this Mac")
        #expect(floats.activeID == "lazygit")
    }

    @Test func aToolFloatMissingOnTheMachine_opensNoPane_andSaysWhereToInstallIt() async {
        runner.reply(Self.lookup, exitingWith: 1)

        floats.toggle(lazygit())

        await waitUntil("the missing tool toast") { !self.missing.isEmpty }
        #expect(
            missing == [
                ToastContent(
                    variant: .warning, title: "lazygit Isn't on air",
                    message: "Install it on air to use it in this workspace.")
            ])
        #expect(spawned.isEmpty)
        #expect(!floats.isOpen)
        #expect(!floats.coversPanes)
    }

    @Test func aCheckThatCannotRun_stillOpensTheFloat_soItsRunShowsWhy() async {
        runner.fail(Self.lookup)

        floats.toggle(lazygit())

        await waitUntil("the float to start") { !self.started.isEmpty }
        #expect(missing.isEmpty)
    }

    @Test func aToolFloatOnThisMac_startsDirectly_withNoCheck() throws {
        machine = .thisMac

        floats.toggle(lazygit())

        #expect(started.isEmpty)
        #expect(runner.ran.isEmpty)
        let surface = try #require(spawned.first)
        #expect(surface.startCount == 1)
        #expect(surface.lastConfig?.machine == nil)
        #expect(surface.lastConfig?.args == ["-l", "-i", "-c", "lazygit --debug"])
    }

    @Test func aKeptFloatCalledFromAnotherMachinesWorkspace_startsAfreshThere() async throws {
        runner.reply(Self.lookup)
        floats.toggle(lazygit())
        await waitUntil("the float to start on air") { !self.started.isEmpty }
        floats.close()
        let onAir = try #require(spawned.first)

        machine = .thisMac
        floats.toggle(lazygit())

        #expect(onAir.terminated, "the Air's float was reused for this Mac's workspace")
        #expect(spawned.count == 2)
        #expect(spawned.last?.lastConfig?.machine == nil)
    }

    @Test func aShownAgainFloatStillServed_opensAtOnce_withNoSecondCheck() async {
        runner.reply(Self.lookup)
        floats.toggle(lazygit())
        await waitUntil("the float to start on air") { !self.started.isEmpty }
        floats.close()

        floats.toggle(lazygit())

        #expect(floats.activeID == "lazygit", "a live float waited on the machine before showing")
        #expect(runner.ran.count == 1)
        #expect(spawned.count == 1)
    }

    @Test func aFloatWhoseRunFailedOnTheMachine_startsAfreshWhenCalledAgain() async throws {
        runner.reply(Self.lookup)
        floats.toggle(lazygit())
        await waitUntil("the float to start on air") { !self.started.isEmpty }
        floats.close()
        let failed = try #require(spawned.first)

        serves = false
        floats.toggle(lazygit())

        await waitUntil("a fresh start on air") { self.started.count == 2 }
        #expect(failed.terminated, "the float came back with its failed run")
    }

    @Test func aFloatPinnedToAFolder_runsInTheWorkspacesFolderOnAnotherMachine() async throws {
        runner.reply(Self.lookup)

        floats.toggle(lazygit(dir: URL(fileURLWithPath: "/Users/me/notes", isDirectory: true)))

        await waitUntil("the float to start on air") { !self.started.isEmpty }
        #expect(started.first?.config.workingDirectory == folder, "this Mac's pinned folder was used on air")
    }

    @Test func endingToolFloats_endsEachOneButScratch() async throws {
        floats.toggle(.scratch)
        floats.close()
        runner.reply(Self.lookup)
        floats.toggle(lazygit())
        await waitUntil("the float to start on air") { self.started.count == 2 }
        let (scratch, tool) = (try #require(spawned.first), try #require(spawned.last))

        floats.endToolFloats()

        #expect(tool.terminated, "a tool float outlived the app's quit")
        #expect(!scratch.terminated, "Scratch, which its tab keeps, ended at quit")
    }

    @Test func aGitFloatOnAMachineTheCheckCannotReach_opens_soItsRunShowsWhy() async {
        floats.probeRepo = { GitRepoStatus.probe($0, on: .remote("air"), completion: $2) }
        runner.fail(Self.lookup)
        runner.fail(FakeRunner.factsArgv)
        var notRepo: [ToastContent] = []
        floats.onRequestToast = { notRepo.append($0) }

        floats.toggle(lazygit(git: true))

        await waitUntil("the float to start") { !self.started.isEmpty }
        #expect(notRepo.isEmpty, "an unreachable machine read as a folder with no repository")
    }

    @Test func aGitFloatWithNoCheck_onAMachineGitCannotReach_opens_soItsRunShowsWhy() async {
        floats.probeRepo = { GitRepoStatus.probe($0, on: .remote("air"), completion: $2) }
        runner.fail(FakeRunner.factsArgv)
        var notRepo: [ToastContent] = []
        floats.onRequestToast = { notRepo.append($0) }

        floats.toggle(lazygit(command: "EDITOR=nvim lazygit", git: true))

        await waitUntil("the float to start") { !self.started.isEmpty }
        #expect(notRepo.isEmpty, "an unreachable machine read as a folder with no repository")
        #expect(!runner.ran.contains { $0.argv == Self.lookup }, "premise: the command check was skipped")
    }

    @Test func aGitFloatWithNoCheck_inAFolderThatIsNotARepo_warnsAndStaysShut() async {
        floats.probeRepo = { GitRepoStatus.probe($0, on: .remote("air"), completion: $2) }
        var notRepo: [ToastContent] = []
        floats.onRequestToast = { notRepo.append($0) }

        floats.toggle(lazygit(command: "EDITOR=nvim lazygit", git: true))

        await waitUntil("the warning") { !notRepo.isEmpty }
        #expect(started.isEmpty)
    }

    @Test func aDirFloatCalledFromAnotherFolder_checksAgainBeforeItStartsAfresh() async {
        runner.reply(Self.lookup)
        floats.toggle(lazygit(persist: .directory))
        await waitUntil("the float to start on air") { !self.started.isEmpty }
        floats.close()

        folder = URL(fileURLWithPath: "/Users/drew/code/other", isDirectory: true)
        floats.toggle(lazygit(persist: .directory))

        await waitUntil("the float to start afresh") { self.started.count == 2 }
        #expect(runner.ran.map(\.folder) == [URL(fileURLWithPath: "/Users/drew/code/app", isDirectory: true), folder])
    }

    @Test func aPinnedGitFloatOnAnotherMachine_namesNoPinInItsWarning() {
        let pinned = lazygit(dir: URL(fileURLWithPath: "/Users/me/notes", isDirectory: true), git: true)

        let outcome = ToolFloatLaunch.outcome(pinned, cwd: folder, on: Self.air, repo: .notARepo, installed: true)

        #expect(outcome == .notRepo(pinned.gitGuardToast(pinned: false)))
        guard case .notRepo(let toast) = outcome else { return }
        #expect(toast.message?.contains("notes") == false, "the warning named this Mac's pin, which air never probed")
    }

    @Test func aCommandTheShellMustRead_opensWithNoCheck() throws {
        floats.toggle(lazygit(command: #"EDITOR="nvim -f " lazygit"#))

        #expect(runner.ran.isEmpty)
        #expect(missing.isEmpty)
        #expect(try #require(started.first).config.args.last == #"EDITOR="nvim -f " lazygit"#)
    }

    @Test func theCheckReadsTheProgramPastEnvironmentWords_andLeavesAnExpandedWordToTheRun() {
        #expect(ToolFloatLaunch.program(in: "lazygit -p .") == "lazygit")
        #expect(ToolFloatLaunch.program(in: "PATH=/opt/tools tool") == nil, "the check would miss its own PATH")
        #expect(ToolFloatLaunch.program(in: #"EDITOR="nvim -f " lazygit"#) == nil)
        #expect(ToolFloatLaunch.program(in: "-f lazygit") == nil)
        #expect(ToolFloatLaunch.program(in: "./bin/tool --flag") == "./bin/tool")
        #expect(ToolFloatLaunch.lookup("EDITOR=nvim lazygit", on: Self.air) == nil)
        #expect(ToolFloatLaunch.lookup("~/bin/tool", on: Self.air) == nil)
        #expect(ToolFloatLaunch.lookup("$HOME/bin/tool", on: Self.air) == nil)
    }

    @Test func aMissingToolIsNamedByItsProgram_notItsEnvironmentOrPath() {
        let spec = lazygit(command: "/opt/bin/lazygit --debug")
        let outcome = ToolFloatLaunch.outcome(spec, cwd: folder, on: Self.air, repo: .notARepo, installed: false)
        guard case .missingTool(let toast) = outcome else {
            Issue.record("expected a missing tool, got \(outcome)")
            return
        }
        #expect(toast.title == "lazygit Isn't on air")
    }

    @Test func aMachineThatNamesNoShell_runsTheCheckAndTheFloatInItsSHELL() {
        let unreported = ShellMachine.machine("box", MachineFacts(home: nil, shell: nil, integration: nil))
        let exec = { (csh: String, other: String) in
            #"case "${SHELL##*/}" in csh|tcsh) exec "$SHELL" -f -c '"# + Self.cshLogin + csh
                + #"';; fish) exec "$SHELL" -l -i -c '"# + other
                + #"';; nu|elvish|xonsh|pwsh|ion|rc) __zen_sh=/bin/sh;; *) __zen_sh=${SHELL:-/bin/sh};; esac; "#
                + #"exec "$__zen_sh" -l -i -c '"#
                + other + "'"
        }

        #expect(
            ToolFloatLaunch.lookup("lazygit", on: unreported)
                == ["/bin/sh", "-c", exec("which lazygit", "command -v lazygit")])
        let config = ToolFloatLaunch.config(lazygit(), cwd: nil, on: unreported)
        #expect([config.command ?? ""] + config.args == ["/bin/sh", "-c", exec("lazygit --debug", "lazygit --debug")])
    }

    @Test func aMachineWhoseShellIsNu_runsTheCheckAndTheFloatInSh() {
        let nu = ShellMachine.machine("box", MachineFacts(home: nil, shell: ["/opt/bin/nu"], integration: nil))

        #expect(ToolFloatLaunch.lookup("lazygit", on: nu) == ["/bin/sh", "-l", "-i", "-c", "command -v lazygit"])
        let config = ToolFloatLaunch.config(lazygit(), cwd: nil, on: nu)
        #expect([config.command ?? ""] + config.args == ["/bin/sh", "-l", "-i", "-c", "lazygit --debug"])
    }

    @Test func aMachineWhoseShellIsTcsh_runsTheCheckWithWhich_andBothReadTheLoginFilesWithoutTheLoginFlag() {
        let tcsh = ShellMachine.machine("box", MachineFacts(home: nil, shell: ["/bin/tcsh"], integration: nil))

        #expect(
            ToolFloatLaunch.lookup("lazygit", on: tcsh) == ["/bin/tcsh", "-f", "-c", Self.cshLogin + "which lazygit"])
        let config = ToolFloatLaunch.config(lazygit(), cwd: nil, on: tcsh)
        #expect([config.command ?? ""] + config.args == ["/bin/tcsh", "-f", "-c", Self.cshLogin + "lazygit --debug"])
    }

    @Test func scratchsLabelIsItsToolFloatID() {
        #expect(ToolFloat.scratch.id == ServerLabel.scratchTool)
    }
}
