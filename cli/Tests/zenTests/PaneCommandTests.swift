import ArgumentParser
import ControlProtocol
import Foundation
import ServerKit
import XCTest

@testable import zen

final class PaneCommandTests: XCTestCase {
    func test_theSubcommandsParseTheirArguments() throws {
        let split = try XCTUnwrap(
            try Zen.parseAsRoot(["pane", "split", "--dir", "down", "--cmd", "make watch", "--pane", "31", "--focus"])
                as? PaneCommands.Split)
        XCTAssertEqual(split.dir, .down)
        XCTAssertEqual(split.cmd, "make watch")
        XCTAssertEqual(split.pane, 31)
        XCTAssertTrue(split.focus)
        XCTAssertEqual(try XCTUnwrap(try Zen.parseAsRoot(["pane", "split"]) as? PaneCommands.Split).dir, .right)

        let send = try XCTUnwrap(
            try Zen.parseAsRoot(["pane", "send", "echo hi", "--enter", "--pane", "7"]) as? PaneCommands.Send)
        XCTAssertEqual(send.text, "echo hi")
        XCTAssertTrue(send.enter)
        XCTAssertEqual(send.pane, 7)
        XCTAssertFalse(send.wait)
        XCTAssertFalse(send.force)

        let waiting = try XCTUnwrap(
            try Zen.parseAsRoot(["pane", "send", "go", "--wait", "--timeout", "30", "--force"]) as? PaneCommands.Send)
        XCTAssertTrue(waiting.wait)
        XCTAssertTrue(waiting.force)
        XCTAssertEqual(waiting.timeout, 30)

        let read = try XCTUnwrap(try Zen.parseAsRoot(["pane", "read", "--lines", "100"]) as? PaneCommands.Read)
        XCTAssertEqual(read.lines, 100)
        XCTAssertNil(read.pane)

        let close = try XCTUnwrap(try Zen.parseAsRoot(["pane", "close", "31", "--force"]) as? PaneCommands.Close)
        XCTAssertEqual(close.pane, 31)
        XCTAssertTrue(close.force)

        XCTAssertEqual(try XCTUnwrap(try Zen.parseAsRoot(["pane", "focus", "32"]) as? PaneCommands.Focus).pane, 32)

        let keys = try XCTUnwrap(try Zen.parseAsRoot(["pane", "keys", "34", "down", "enter"]) as? PaneCommands.Keys)
        XCTAssertEqual(keys.pane, 34)
        XCTAssertEqual(keys.keys, [.down, .enter])
        XCTAssertFalse(keys.force)
        let forced = try XCTUnwrap(
            try Zen.parseAsRoot(["pane", "keys", "34", "enter", "--force"]) as? PaneCommands.Keys)
        XCTAssertTrue(forced.force)
        XCTAssertEqual(forced.keys, [.enter])

        let interrupt = try XCTUnwrap(try Zen.parseAsRoot(["pane", "interrupt", "34"]) as? PaneCommands.Interrupt)
        XCTAssertEqual(interrupt.pane, 34)

        XCTAssertEqual(try XCTUnwrap(try Zen.parseAsRoot(["pane", "get", "34"]) as? PaneCommands.Get).pane, 34)
        XCTAssertNil(try XCTUnwrap(try Zen.parseAsRoot(["pane", "get"]) as? PaneCommands.Get).pane)
    }

    func test_moveTakesADirection_andArrangeTakesOneChange() throws {
        let move = try XCTUnwrap(
            try Zen.parseAsRoot(["pane", "move", "31", "--dir", "left"]) as? PaneCommands.Move)
        XCTAssertEqual(move.args, ControlArgs(pane: 31, toward: .left))
        for (words, arrangement) in [
            (["--flip", "vertical"], PaneArrangement.flipVertical), (["--flip", "horizontal"], .flipHorizontal),
            (["--equalize"], .equalize), (["--equalize-all"], .equalizeAll),
        ] {
            let arrange = try XCTUnwrap(
                try Zen.parseAsRoot(["pane", "arrange", "--pane", "31", "--focus"] + words) as? PaneCommands.Arrange)
            XCTAssertEqual(arrange.args, ControlArgs(focus: true, pane: 31, arrangement: arrangement))
        }
        for words in [
            ["move", "31"], ["move", "--dir", "left"], ["arrange", "31"], ["arrange", "--equalize"],
            ["arrange", "31", "--equalize-all", "--equalize"],
        ] {
            XCTAssertThrowsError(try Zen.parseAsRoot(["pane"] + words), "\(words)")
        }
    }

    func test_auxiliaryPanesParseTheirTargetsAndCommands() throws {
        let drawer = try XCTUnwrap(
            Zen.parseAsRoot([
                "pane", "drawer", "bottom", "--tab", "w1.t3", "--focus", "--cwd", "child",
                "--", "echo", "two words", "--flag",
            ]) as? PaneCommands.Drawer)
        XCTAssertEqual(
            drawer.options.args(edge: drawer.edge, folder: "/work"),
            ControlArgs(
                tab: "w1.t3", focus: true, edge: .bottom, cwd: "/work/child", command: "echo 'two words' --flag"))

        let right = try XCTUnwrap(Zen.parseAsRoot(["pane", "drawer", "right"]) as? PaneCommands.Drawer)
        XCTAssertEqual(right.options.args(edge: right.edge), ControlArgs(edge: .right))

        let scratch = try XCTUnwrap(
            Zen.parseAsRoot(["pane", "scratch", "--workspace", "./work", "--cwd", "~/src", "--", "make; pwd"])
                as? PaneCommands.Scratch)
        XCTAssertEqual(
            scratch.options.args(folder: "/tmp"),
            ControlArgs(workspace: "/tmp/work", cwd: "~/src", command: "make; pwd"))
        XCTAssertEqual(
            try XCTUnwrap(Zen.parseAsRoot(["pane", "scratch"]) as? PaneCommands.Scratch).options.args(), ControlArgs())
    }

    func test_auxiliaryPanesRejectUnknownOptionsAndConflictingTargets() {
        for verb in [["drawer", "right"], ["scratch"]] {
            for invalid in [["--typo"], ["--tab", "w1.t3", "--workspace", "Work"], ["echo", "hello"]] {
                XCTAssertEqual(Zen.exitCode(parsing: ["pane"] + verb + invalid), 2)
            }
        }
        XCTAssertEqual(Zen.exitCode(parsing: ["pane", "drawer", "down"]), 2)
        XCTAssertEqual(Zen.exitCode(parsing: ["pane", "drawer"]), 2)
    }

    func test_snapshotSendsItsPane_andOutResolvedAgainstThisFolder() throws {
        let snapshot = try XCTUnwrap(
            try Zen.parseAsRoot(["pane", "snapshot", "demo", "--out", "shots/a.png"]) as? PaneCommands.Snapshot)
        XCTAssertEqual(
            snapshot.args(folder: "/work/app", isRelay: false),
            ControlArgs(path: "/work/app/shots/a.png", pane: .name("demo")))
        let bare = try XCTUnwrap(try Zen.parseAsRoot(["pane", "snapshot", "--pane", "31"]) as? PaneCommands.Snapshot)
        XCTAssertEqual(bare.args(folder: "/work", isRelay: false), ControlArgs(pane: 31))
        XCTAssertThrowsError(try Zen.parseAsRoot(["pane", "snapshot"]))
    }

    func test_aSnapshotsSelectorGoesToEitherApp_andItsPathOnlyToThisMachines() throws {
        let snapshot = try XCTUnwrap(
            try Zen.parseAsRoot(["pane", "snapshot", "demo", "--selector", "#guides", "--out", "a.png"])
                as? PaneCommands.Snapshot)
        XCTAssertEqual(
            snapshot.args(folder: "/work", isRelay: false),
            ControlArgs(path: "/work/a.png", pane: .name("demo"), selector: "#guides"))
        XCTAssertEqual(
            snapshot.args(folder: "/work", isRelay: true), ControlArgs(pane: .name("demo"), selector: "#guides"))
    }

    func test_aSnapshotRefusesAnEmptySelector() {
        XCTAssertEqual(Zen.exitCode(parsing: ["pane", "snapshot", "demo", "--selector", ""]), 2)
    }

    func test_aRelayedSnapshotsBytesLandInTheFileAskedFor_andALocalOneIsKeptAsWritten() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "relayed-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: file) }
        let png = Data([0x89, 0x50, 0x4E, 0x47])
        let relayed = SnapshotResult(pane: 7, path: "/mac/7.png", width: 20, height: 10, scale: 2, png: png)

        let kept = try PaneCommands.Snapshot.kept(relayed, at: file.path)

        XCTAssertEqual(kept, SnapshotResult(pane: 7, path: file.path, width: 20, height: 10, scale: 2))
        XCTAssertEqual(try Data(contentsOf: file), png)
        let local = SnapshotResult(pane: 7, path: "/mac/7.png", width: 20, height: 10, scale: 2)
        XCTAssertEqual(try PaneCommands.Snapshot.kept(local, at: file.path), local)
    }

    func test_aPaneArgumentTakesAName() throws {
        let focus = try XCTUnwrap(try Zen.parseAsRoot(["pane", "focus", "review"]) as? PaneCommands.Focus)
        XCTAssertEqual(focus.pane, .name("review"))
        let send = try XCTUnwrap(try Zen.parseAsRoot(["pane", "send", "hi", "--pane", "review"]) as? PaneCommands.Send)
        XCTAssertEqual(send.pane, .name("review"))
        XCTAssertEqual(
            try XCTUnwrap(try Zen.parseAsRoot(["pane", "get", "review"]) as? PaneCommands.Get).pane, .name("review"))
        let keys = try XCTUnwrap(try Zen.parseAsRoot(["pane", "keys", "review", "enter"]) as? PaneCommands.Keys)
        XCTAssertEqual(keys.pane, .name("review"))
        let interrupt = try XCTUnwrap(try Zen.parseAsRoot(["pane", "interrupt", "review"]) as? PaneCommands.Interrupt)
        XCTAssertEqual(interrupt.pane, .name("review"))
        XCTAssertEqual(try XCTUnwrap(try Zen.parseAsRoot(["wait", "review"]) as? WaitCommand).pane, .name("review"))
    }

    func test_everyPaneVerbTakesItsPaneAsAnArgumentOrWithPaneOption() throws {
        for verb in ["split", "focus", "close", "interrupt", "read", "get"] {
            for form in [[verb, "review"], [verb, "--pane", "review"]] {
                let parsed = try Zen.parseAsRoot(["pane"] + form)
                let pane =
                    (parsed as? PaneCommands.Split)?.pane ?? (parsed as? PaneCommands.Focus)?.pane
                    ?? (parsed as? PaneCommands.Close)?.pane ?? (parsed as? PaneCommands.Interrupt)?.pane
                    ?? (parsed as? PaneCommands.Read)?.pane ?? (parsed as? PaneCommands.Get)?.pane
                XCTAssertEqual(pane, .name("review"), "pane \(form.joined(separator: " "))")
            }
            XCTAssertEqual(
                Zen.exitCode(parsing: ["pane", verb, "31", "--pane", "31"]), 2, "pane \(verb) twice")
        }
        for form in [["wait", "review"], ["wait", "--pane", "review"]] {
            XCTAssertEqual(try XCTUnwrap(try Zen.parseAsRoot(form) as? WaitCommand).pane, .name("review"))
        }
        XCTAssertEqual(Zen.exitCode(parsing: ["wait", "31", "--pane", "31"]), 2)
        XCTAssertEqual(Zen.exitCode(parsing: ["wait", "--pane", "31", "--children", "any"]), 2)
    }

    func test_sendTakesThePaneBeforeTheTextOrWithPaneOption() throws {
        let leading = try XCTUnwrap(try Zen.parseAsRoot(["pane", "send", "31", "hi", "--enter"]) as? PaneCommands.Send)
        XCTAssertEqual(leading.pane, 31)
        XCTAssertEqual(leading.text, "hi")
        XCTAssertTrue(leading.enter)

        let option = try XCTUnwrap(try Zen.parseAsRoot(["pane", "send", "--pane", "31", "hi"]) as? PaneCommands.Send)
        XCTAssertEqual(option.pane, 31)
        XCTAssertEqual(option.text, "hi")

        let mine = try XCTUnwrap(try Zen.parseAsRoot(["pane", "send", "31"]) as? PaneCommands.Send)
        XCTAssertNil(mine.pane)
        XCTAssertEqual(mine.text, "31")

        XCTAssertEqual(Zen.exitCode(parsing: ["pane", "send", "31", "hi", "--pane", "31"]), 2)
        XCTAssertEqual(Zen.exitCode(parsing: ["pane", "send", "31", "hi", "there"]), 2)
    }

    func test_keysTakeThePaneFirstOrWithPaneOption() throws {
        let option = try XCTUnwrap(
            try Zen.parseAsRoot(["pane", "keys", "--pane", "review", "down", "enter"]) as? PaneCommands.Keys)
        XCTAssertEqual(option.pane, .name("review"))
        XCTAssertEqual(option.keys, [.down, .enter])

        XCTAssertEqual(Zen.exitCode(parsing: ["pane", "keys", "31", "enter", "--pane", "31"]), 2)
        XCTAssertEqual(Zen.exitCode(parsing: ["pane", "keys", "--pane", "31"]), 2)
        XCTAssertEqual(Zen.exitCode(parsing: ["pane", "keys"]), 2)
    }

    func test_runsFloatAndTabFlagsSetFloat_andNeitherLeavesItToThePlan() throws {
        let float = try XCTUnwrap(try Zen.parseAsRoot(["pane", "run", "--float", "htop"]) as? PaneCommands.Run)
        let tab = try XCTUnwrap(try Zen.parseAsRoot(["pane", "run", "--tab", "htop"]) as? PaneCommands.Run)
        let neither = try XCTUnwrap(try Zen.parseAsRoot(["pane", "run", "htop"]) as? PaneCommands.Run)

        XCTAssertEqual(try float.options(in: "/").float, true)
        XCTAssertEqual(try tab.options(in: "/").float, false)
        XCTAssertNil(try neither.options(in: "/").float)
        XCTAssertThrowsError(try Zen.parseAsRoot(["pane", "run", "--float", "--tab", "htop"]))
    }

    func test_runTakesItsOptionsThenTheWholeCommand() throws {
        let run = try XCTUnwrap(
            try Zen.parseAsRoot([
                "pane", "run", "--name", "review", "--task", "Review x.swift", "--split", "down", "--pane", "31",
                "--focus", "--keep", "--outlive-parent", "claude", "--model", "opus",
            ]) as? PaneCommands.Run)
        XCTAssertEqual(run.name, "review")
        XCTAssertEqual(run.task, "Review x.swift")
        XCTAssertEqual(run.split, .down)
        XCTAssertEqual(run.pane, 31)
        XCTAssertTrue(run.focus)
        XCTAssertTrue(run.keep)
        XCTAssertTrue(run.outliveParent)
        XCTAssertEqual(run.command, ["claude", "--model", "opus"])

        let plain = try XCTUnwrap(try Zen.parseAsRoot(["pane", "run", "npm run dev"]) as? PaneCommands.Run)
        XCTAssertEqual(plain.command, ["npm run dev"])
        XCTAssertNil(plain.split)
        XCTAssertFalse(plain.keep)
        XCTAssertFalse(plain.outliveParent)
        XCTAssertFalse(plain.wait)

        let waiting = try XCTUnwrap(
            try Zen.parseAsRoot(["pane", "run", "--wait", "--timeout", "30", "claude"]) as? PaneCommands.Run)
        XCTAssertTrue(waiting.wait)
        XCTAssertEqual(waiting.timeout, 30)
        XCTAssertEqual(waiting.command, ["claude"])

        let server = try XCTUnwrap(
            try Zen.parseAsRoot([
                "pane", "run", "--name", "dev", "--wait", "--output", "ready on", "--", "npm", "run", "dev",
            ]) as? PaneCommands.Run)
        XCTAssertEqual(server.output, "ready on")
        XCTAssertEqual(server.commandLine, "npm run dev")
    }

    func test_runRejectsUnknownOptionsBeforeTheCommand() {
        for option in ["--wiat", "-z"] {
            for options in [[], ["--name", "dev"]] {
                let arguments = ["pane", "run"] + options + [option, "echo", "hi"]
                XCTAssertThrowsError(try Zen.parseAsRoot(arguments)) {
                    XCTAssertEqual(Zen.exitCode(for: $0), .validationFailure)
                    XCTAssertEqual(Zen.message(for: $0), "Unknown option '\(option)'.")
                }
            }
        }
    }

    func test_runPassesThroughOptionsAfterTheCommandOrSeparator() throws {
        for (arguments, commandLine) in [
            (["echo", "--wiat"], "echo --wiat"),
            (["ls", "-la"], "ls -la"),
            (["--", "--anything"], "--anything"),
            (["--name", "foo", "--", "--wiat"], "--wiat"),
            (["-", "--wiat"], "- --wiat"),
        ] {
            let run = try XCTUnwrap(try Zen.parseAsRoot(["pane", "run"] + arguments) as? PaneCommands.Run)
            XCTAssertEqual(run.commandLine, commandLine)
        }
    }

    func test_replaceAsksToReplace_andNeedsAName() throws {
        let replacing = try XCTUnwrap(
            try Zen.parseAsRoot(["pane", "run", "--name", "dev", "--replace", "npm run dev"]) as? PaneCommands.Run)
        XCTAssertTrue(try replacing.options(in: "/").replace)
        let plain = try XCTUnwrap(
            try Zen.parseAsRoot(["pane", "run", "--name", "dev", "npm run dev"]) as? PaneCommands.Run)
        XCTAssertFalse(try plain.options(in: "/").replace)
        XCTAssertThrowsError(try Zen.parseAsRoot(["pane", "run", "--replace", "npm run dev"]))
    }

    func test_runCwdIsAFolderResolvedFromHere() throws {
        let here = FileManager.default.temporaryDirectory.appendingPathComponent("zen-cwd-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: here.appendingPathComponent("app"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: here) }

        let run = try XCTUnwrap(try Zen.parseAsRoot(["pane", "run", "--cwd", "app", "claude"]) as? PaneCommands.Run)
        XCTAssertEqual(try run.options(in: here.path).cwd, here.appendingPathComponent("app").standardizedFileURL.path)
        XCTAssertNil(
            try XCTUnwrap(try Zen.parseAsRoot(["pane", "run", "claude"]) as? PaneCommands.Run).options(in: here.path)
                .cwd)

        let missing = try XCTUnwrap(
            try Zen.parseAsRoot(["pane", "run", "--cwd", "gone", "claude"]) as? PaneCommands.Run)
        XCTAssertThrowsError(try missing.options(in: here.path))
    }

    func test_runSendsOneArgumentAsALineAndQuotesSeveral() throws {
        let separated = try XCTUnwrap(
            try Zen.parseAsRoot(["pane", "run", "--name", "dev", "--", "sh", "-c", "sleep 1"]) as? PaneCommands.Run)
        XCTAssertEqual(separated.commandLine, "sh -c 'sleep 1'")

        let words = try XCTUnwrap(try Zen.parseAsRoot(["pane", "run", "echo", "it's"]) as? PaneCommands.Run)
        XCTAssertEqual(words.commandLine, "echo 'it'\\''s'")

        let line = try XCTUnwrap(try Zen.parseAsRoot(["pane", "run", "npm run dev && exit"]) as? PaneCommands.Run)
        XCTAssertEqual(line.commandLine, "npm run dev && exit")
    }

    func test_runAsksForHelpBeforeACommandAndRunsItAfterTheSeparator() throws {
        for flag in ["--help", "-h"] {
            XCTAssertThrowsError(try Zen.parseAsRoot(["pane", "run", flag])) {
                XCTAssertEqual(Zen.exitCode(for: $0), .success)
                XCTAssertTrue(Zen.fullMessage(for: $0).contains("--outlive-parent"), "\(flag) prints pane run's help")
            }
            XCTAssertEqual(Zen.exitCode(parsing: ["pane", "run", flag]), 0)
        }
        let literal = try XCTUnwrap(try Zen.parseAsRoot(["pane", "run", "--", "--help"]) as? PaneCommands.Run)
        XCTAssertEqual(literal.commandLine, "--help")
        let passed = try XCTUnwrap(try Zen.parseAsRoot(["pane", "run", "claude", "--help"]) as? PaneCommands.Run)
        XCTAssertEqual(passed.commandLine, "claude --help")
    }

    func test_runWithoutACommandOrWithADigitNameIsAUsageError() {
        XCTAssertEqual(Zen.exitCode(parsing: ["pane", "run"]), 2)
        XCTAssertEqual(Zen.exitCode(parsing: ["pane", "run", "--"]), 2)
        XCTAssertEqual(Zen.exitCode(parsing: ["pane", "run", "--name", "42", "claude"]), 2)
        XCTAssertEqual(Zen.exitCode(parsing: ["pane", "run", "--split", "left", "claude"]), 2)
        XCTAssertNoThrow(try Zen.parseAsRoot(["pane", "run", "--wait", "--timeout", "900", "claude"]))
        XCTAssertNoThrow(try Zen.parseAsRoot(["pane", "send", "go", "--wait", "--timeout", "900"]))
        XCTAssertEqual(Zen.exitCode(parsing: ["pane", "run", "--output", "ready", "npm run dev"]), 2)
        XCTAssertEqual(Zen.exitCode(parsing: ["pane", "run", "--wait", "--output", "", "npm run dev"]), 2)
        XCTAssertEqual(Zen.exitCode(parsing: ["pane", "run", "--wait", "--output", "a\nb", "npm run dev"]), 2)
    }

    func test_aBadDirectionLineCountOrKeyIsAUsageError() {
        XCTAssertEqual(Zen.exitCode(parsing: ["pane", "split", "--dir", "left"]), 2)
        XCTAssertEqual(Zen.exitCode(parsing: ["pane", "read", "--lines", "0"]), 2)
        XCTAssertEqual(Zen.exitCode(parsing: ["pane", "send", "go", "--wait", "--timeout", "0"]), 2)
        XCTAssertEqual(Zen.exitCode(parsing: ["pane", "keys", "34", "down", "ctrl-1"]), 2)
        XCTAssertEqual(Zen.exitCode(parsing: ["pane", "keys", "34"]), 2)
        XCTAssertEqual(Zen.exitCode(parsing: ["pane", "interrupt"]), 2)
    }

    func test_aRunStartsInThisMachinesConfiguredShell_withTheServersBinOverZensOwnFolder() throws {
        let config = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(
            at: config.appendingPathComponent("zen-term"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: config) }
        try "shell = /opt/bin/fish\nshell-args = -l\n".write(
            to: config.appendingPathComponent("zen-term/config"), atomically: true, encoding: .utf8)
        let environment = ["XDG_CONFIG_HOME": config.path, "HOME": "/home/me", "SHELL": "/bin/zsh"]
        let zen = URL(fileURLWithPath: "/elsewhere/zen")
        let facts = ServerMachineFacts(home: "/home/me", shell: ["/bin/bash"], integration: nil, bin: "/App/bin")

        let served = PaneCommands.Run.launch(facts, environment: environment, folder: "/work", zen: zen)
        let unserved = PaneCommands.Run.launch(nil, environment: [:], folder: "/work", zen: zen)

        XCTAssertEqual(served.shell, ["/opt/bin/fish", "-l"])
        XCTAssertEqual(served.appBin, "/App/bin", "zen outside the app put its own folder on PATH")
        XCTAssertEqual(served.facts.bin, "/App/bin")
        XCTAssertEqual(served.folder, "/work")
        XCTAssertEqual(unserved.appBin, "/elsewhere", "with no server fact, zen's own folder holds the app's binaries")
    }
}
