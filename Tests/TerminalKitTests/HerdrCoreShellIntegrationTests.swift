import AppKit
import XCTest

@testable import TerminalKit

final class HerdrCoreShellIntegrationTests: HerdrCoreTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("zsi-\(UUID().uuidString.prefix(6))")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "PS1='zen%# '\n".write(to: folder.appendingPathComponent(".zshrc"), atomically: true, encoding: .utf8)
    }

    override func tearDown() {
        super.tearDown()
        if let folder { try? FileManager.default.removeItem(at: folder) }
    }

    private func launch(_ argv: [String]) throws -> ShellIntegrationLaunch {
        let resources = try XCTUnwrap(ShellIntegrationLaunch.resourcesDirectory)
        var launch = ShellIntegrationLaunch.make(
            argv: argv, inherited: ["ZDOTDIR": folder.path, "HOME": folder.path], resources: resources)
        if Self.settings["ZENTERM_SPIKE_NO_INTEGRATION"] != nil {
            launch.environment["ZDOTDIR"] = folder.path
            launch.environment["GHOSTTY_ZSH_ZDOTDIR"] = nil
        }
        return launch
    }

    private func startZsh() throws -> String {
        let launch = try launch(["/bin/zsh", "-il"])
        XCTAssertEqual(launch.shell, .zsh)
        return try run(launch.argv, env: launch.environment, cwd: folder.path)
    }

    private func promptRows(_ grid: TerminalGrid) -> Int {
        (0..<grid.rowCount).filter { grid.row($0)?.prompt == .start }.count
    }

    private func awaitPrompt(_ surface: GhosttySurface, _ grid: TerminalGrid, count: Int = 1) -> Bool {
        waitFor { self.promptRows(grid) >= count && !surface.isBusy }
    }

    func test_shellDetectionMatchesLibghostty() {
        let resources = "/r/ghostty"
        XCTAssertNil(ShellIntegrationLaunch.make(argv: ["/bin/bash"], inherited: [:], resources: resources).shell)
        let bash = ShellIntegrationLaunch.make(
            argv: ["/opt/homebrew/bin/bash", "--norc"], inherited: ["HOME": "/h"], resources: resources)
        XCTAssertEqual(bash.argv, ["/opt/homebrew/bin/bash", "--posix"])
        XCTAssertEqual(bash.environment["ENV"], "/r/ghostty/shell-integration/bash/ghostty.bash")
        XCTAssertEqual(bash.environment["GHOSTTY_BASH_INJECT"], "1 --norc")
        XCTAssertNil(
            ShellIntegrationLaunch.make(argv: ["bash", "-c", "x"], inherited: [:], resources: resources).shell)
        let zsh = ShellIntegrationLaunch.make(argv: ["zsh"], inherited: ["ZDOTDIR": "/z"], resources: resources)
        XCTAssertEqual(zsh.environment["ZDOTDIR"], "/r/ghostty/shell-integration/zsh")
        XCTAssertEqual(zsh.environment["GHOSTTY_ZSH_ZDOTDIR"], "/z")
        let fish = ShellIntegrationLaunch.make(argv: ["fish"], inherited: [:], resources: resources)
        XCTAssertEqual(fish.environment["XDG_DATA_DIRS"], "/r/ghostty/shell-integration:/usr/local/share:/usr/share")
        let nu = ShellIntegrationLaunch.make(argv: ["nu"], inherited: [:], resources: resources)
        XCTAssertEqual(nu.argv, ["nu", "--execute", "use ghostty *"])
        XCTAssertEqual(zsh.environment["TERM"], "xterm-ghostty")
        XCTAssertEqual(zsh.environment["TERMINFO"], "/r/terminfo")
    }

    func test_zshWithClientInjectedIntegrationMarksPromptsAndDrivesBusyLive() throws {
        let terminal = try startZsh()
        let spy = SurfaceSpy()
        let (surface, _, grid) = try attachedSurface(to: terminal, delegate: spy)
        XCTAssertTrue(awaitPrompt(surface, grid), "no OSC 133 prompt: \(screen(grid).filter { !$0.isEmpty })")
        XCTAssertTrue(waitFor(5) { spy.cwds.last?.lastPathComponent == self.folder.lastPathComponent }, "\(spy.cwds)")

        try type("sleep 2\r")
        XCTAssertTrue(waitFor(2) { surface.isBusy }, "a running command reads busy")
        XCTAssertTrue(waitFor(10) { !surface.isBusy }, "back at the prompt reads idle")
        XCTAssertGreaterThanOrEqual(promptRows(grid), 2)

        try type("false\r")
        XCTAssertTrue(waitFor(5) { spy.finished.last?.exitCode == 1 }, "OSC 133;D exit code: \(spy.finished)")
        XCTAssertTrue(spy.titles.contains { $0.contains("false") || $0.contains("sleep") }, "\(spy.titles)")
        print("SPIKE zsh live: titles \(spy.titles), cwds \(spy.cwds.map(\.path)), finished \(spy.finished)")
    }

    func test_zshPromptMarksAndBusyAfterAReattach() throws {
        let terminal = try startZsh()
        let (first, _, firstGrid) = try attachedSurface(to: terminal)
        XCTAssertTrue(awaitPrompt(first, firstGrid))
        try type("echo one\r")
        XCTAssertTrue(waitFor { self.promptRows(firstGrid) >= 2 && !first.isBusy })
        let livePrompts = promptRows(firstGrid)
        detachAll()

        let spy = SurfaceSpy()
        let (surface, attachment, grid) = try attachedSurface(to: terminal, delegate: spy)
        XCTAssertNotNil(awaitLine(grid) { $0 == "one" })
        settle(1)
        let replayed = String(decoding: attachment.received, as: UTF8.self)
        print(
            "SPIKE zsh reattach: busy \(surface.isBusy), prompt rows \(promptRows(grid)) of \(livePrompts), "
                + "cwds \(spy.cwds.map(\.path)), titles \(spy.titles), 133 in replay "
                + "\(replayed.contains("\u{1b}]133;")), OSC 7 in replay \(replayed.contains("\u{1b}]7;"))")
        XCTAssertEqual(spy.cwds.last?.lastPathComponent, folder.lastPathComponent, "pwd survives the reattach")
        XCTAssertFalse(spy.titles.isEmpty, "title survives the reattach")
        XCTAssertFalse(surface.isBusy, "an idle shell reads idle right after a reattach")
        XCTAssertEqual(promptRows(grid), livePrompts, "prompt marks survive the reattach")

        try type("sleep 2\r")
        XCTAssertTrue(waitFor(2) { surface.isBusy }, "busy tracking works live after a reattach")
        XCTAssertTrue(waitFor(10) { !surface.isBusy })
    }

    func test_bashFishElvishNushellWhereInstalled() throws {
        let candidates = ["/opt/homebrew/bin/bash", "/usr/local/bin/bash", "fish", "elvish", "nu"]
        let found = candidates.compactMap { name -> String? in
            let paths = name.hasPrefix("/") ? [name] : ["/opt/homebrew/bin/\(name)", "/usr/local/bin/\(name)"]
            return paths.first { FileManager.default.isExecutableFile(atPath: $0) }
        }
        try XCTSkipIf(found.isEmpty, "none of bash (non-Apple), fish, elvish, nu is installed")
        for path in found {
            let launch = try launch([path])
            let terminal = try run(launch.argv, env: launch.environment, cwd: folder.path)
            let (surface, _, grid) = try attachedSurface(to: terminal)
            XCTAssertTrue(awaitPrompt(surface, grid), "\(path): no OSC 133 prompt")
            detachAll()
        }
    }

    func test_clientTermAndTerminfoReachTheProgram() throws {
        let resources = try XCTUnwrap(ShellIntegrationLaunch.resourcesDirectory)
        let launch = ShellIntegrationLaunch.make(
            argv: ["/bin/sh"], inherited: [:], resources: resources,
            terminfo: Self.settings["ZENTERM_SPIKE_NO_INTEGRATION"] == nil)
        let script = """
            printf 'TERM=%s PROGRAM=%s\\n' "$TERM" "$TERM_PROGRAM"
            infocmp -x >/dev/null 2>&1 && echo INFOCMP=ok || echo INFOCMP=missing
            printf 'SMULX=%s\\n' "$(tput Smulx 2>/dev/null | od -An -c | tr -d ' \\n' | head -c 12)"
            read x
            """
        let terminal = try run(["/bin/sh", "-c", script], env: launch.environment)
        let (_, _, grid) = try attachedSurface(to: terminal)
        let term = try XCTUnwrap(awaitLine(grid) { $0.hasPrefix("TERM=") }, "\(screen(grid))")
        let info = awaitLine(grid) { $0.hasPrefix("INFOCMP=") }
        let smulx = awaitLine(grid) { $0.hasPrefix("SMULX=") }
        print("SPIKE TERM: \(term) | \(info ?? "nil") | \(smulx ?? "nil")")
        XCTAssertEqual(term, "TERM=xterm-ghostty PROGRAM=ghostty")
        XCTAssertEqual(info, "INFOCMP=ok", "the bundled terminfo resolves xterm-ghostty")
        XCTAssertNotEqual(smulx, "SMULX=", "xterm-ghostty's extended underline capability is found")
    }
}
