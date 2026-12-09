import AppKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .serialized)
@MainActor
final class ToolFloatMachineTests {
    private static let air = ShellMachine.machine(
        "air", MachineFacts(home: "/Users/drew", shell: ["/bin/zsh"], integration: nil))
    private static let lookup = ["/bin/zsh", "-l", "-c", "command -v 'lazygit'"]

    private let root = NSView(frame: NSRect(x: 0, y: 0, width: 1200, height: 700))
    private let folder = URL(fileURLWithPath: "/Users/drew/code/app", isDirectory: true)
    private let runner = FakeRunner.install()
    private var machine = ToolFloatMachineTests.air
    private var spawned: [RecordingSurface] = []
    private var started: [(tool: String, config: TerminalSurfaceConfig)] = []
    private var missing: [ToastContent] = []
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
            yieldFocus: {}, restoreFocus: {},
            makeSurface: { [weak self] in
                let surface = RecordingSurface()
                self?.spawned.append(surface)
                return surface
            },
            startShell: { [weak self] tool, _, _, config in self?.started.append((tool, config)) },
            resolveRepoRoot: { $2(nil) })
        floats.onToolMissing = { [weak self] in self?.missing.append($0) }
    }

    isolated deinit {
        floats.shutdown()
        MachineCommand.runOverrideForTesting = nil
    }

    private func lazygit(persist: ToolFloat.Persistence = .window) -> ToolFloat {
        ToolFloat(
            id: "lazygit", order: 1, title: "Lazygit", icon: "arrow.triangle.branch", command: "lazygit --debug",
            dir: nil, widthFraction: 0.8, heightFraction: 0.8, requiresGitRepo: false, persist: persist,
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
        #expect(runner.ran == [Ran(machine: .remote("air"), argv: Self.lookup, folder: nil)])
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

    @Test func theCheckRunsTheMachinesLoginShell_orItsSHELLWhenTheServerNamesNone() {
        let unreported = ShellMachine.machine("box", MachineFacts(home: nil, shell: nil, integration: nil))
        let fish = ShellMachine.machine("fishy", MachineFacts(home: nil, shell: ["/usr/bin/fish"], integration: nil))

        #expect(ToolFloatLaunch.lookup("lazygit --debug", on: Self.air) == Self.lookup)
        #expect(ToolFloatLaunch.lookup("it's", on: fish) == ["/usr/bin/fish", "-l", "-c", #"command -v 'it\'s'"#])
        #expect(
            ToolFloatLaunch.lookup("lazygit", on: unreported) == [
                "/bin/sh", "-c", #"exec "${SHELL:-/bin/sh}" -l -c 'command -v '\''lazygit'\'''"#,
            ])
    }

    @Test func scratchsLabelIsItsToolFloatID() {
        #expect(ToolFloat.scratch.id == ServerLabel.scratchTool)
    }
}
