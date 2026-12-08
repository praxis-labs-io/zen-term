import XCTest

final class RefuseLooseBashHookTests: XCTestCase {
    private static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private static let hook = repoRoot.appendingPathComponent(".claude/hooks/refuse-loose-bash.py")

    // Loads the hook once and runs its `main` per payload, so a batch of cases costs one Python start.
    private static let driver = """
        import importlib.util, io, json, sys
        spec = importlib.util.spec_from_file_location("hook", sys.argv[1])
        hook = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(hook)
        results = []
        for payload in json.load(sys.stdin):
            sys.stdin, sys.stderr = io.StringIO(payload), io.StringIO()
            results.append({"status": hook.main(), "stderr": sys.stderr.getvalue()})
        sys.__stdout__.write(json.dumps(results))
        """

    private static func payload(tool: String, command: String) throws -> String {
        let payload: [String: Any] = [
            "session_id": "s1", "transcript_path": "/tmp/t.jsonl", "cwd": repoRoot.path,
            "permission_mode": "default", "hook_event_name": "PreToolUse", "tool_name": tool,
            "tool_input": ["command": command, "description": "d"], "tool_use_id": "toolu_1",
        ]
        return String(decoding: try JSONSerialization.data(withJSONObject: payload), as: UTF8.self)
    }

    private func run(_ commands: [String], tool: String = "Bash") throws -> [(status: Int32, stderr: String)] {
        let payloads = try commands.map { try Self.payload(tool: tool, command: $0) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3", "-c", Self.driver, Self.hook.path]
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        input.fileHandleForWriting.write(try JSONSerialization.data(withJSONObject: payloads))
        try input.fileHandleForWriting.close()
        let printed = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "the hook driver failed")
        let results = try XCTUnwrap(JSONSerialization.jsonObject(with: printed) as? [[String: Any]])
        XCTAssertEqual(results.count, commands.count, "the hook driver skipped a case")
        return try results.map { (Int32(try XCTUnwrap($0["status"] as? Int)), try XCTUnwrap($0["stderr"] as? String)) }
    }

    private func assertRefused(_ commands: [String], naming names: [String], line: UInt = #line) throws {
        for (command, result) in zip(commands, try run(commands)) {
            XCTAssertEqual(result.status, 2, command, line: line)
            for name in names {
                XCTAssertTrue(result.stderr.contains(name), "\(command): \(result.stderr)", line: line)
            }
        }
    }

    private func assertPasses(_ commands: [String], line: UInt = #line) throws {
        for (command, result) in zip(commands, try run(commands)) {
            XCTAssertEqual(result.status, 0, "\(command): \(result.stderr)", line: line)
        }
    }

    func testRefusesLooseKillsAndNamesTheSafeWays() throws {
        try assertRefused(
            [
                "pkill -f Products/Debug/ZenTerm", "killall ZenTerm", "pkill -9 -f ZenTermTests",
                "kill $(pgrep -f ZenTerm)", "pgrep -f ZenTerm | xargs kill", "cd x && pkill -f 'Debug/ZenTerm'",
                "kill `pgrep ZenTerm`", "bash -c 'pkill -f ZenTerm'", #"kill "$(pgrep -f ZenTerm)""#,
                "pgrep -f ZenTerm | xargs -r kill", "sudo -n pkill -f ZenTerm", #"bash -lc "pkill -f ZenTerm""#,
                #"eval "pkill -f ZenTerm""#, #"pkill -f 'ZenTerm|\.build/.*/ZenTerm$'"#, "pkill -f Products/Debug",
                "pkill -f xctest", "echo 'see <<notes'\npkill -f ZenTerm", "env -u UNUSED pkill -f ZenTerm",
                "sudo -u root pkill -f ZenTerm", "pgrep -f ZenTerm | xargs -I {} kill {}",
                "if true; then pkill -f ZenTerm; fi",
            ],
            naming: ["zt-drive.sh quit", #"pgrep -f '\.build/.*/ZenTerm$'"#])
        XCTAssertEqual(
            try runHook(command: "pkill -f ZenTerm"), 2, "the hook must refuse when run as Claude Code runs it")
    }

    func testRefusesCommitsThatSkipHooks() throws {
        try assertRefused(
            [
                "git commit --no-verify -m x", "git commit -n -m x", "git commit -anm x", "git -C /tmp/w commit -n",
                "git commit -m x --no-ver", "git status && git commit -n", "bash -c 'git commit -n'",
                "git -c core.hooksPath=/dev/null commit -m x", "if git commit -n -m x; then true; fi",
            ],
            naming: ["bin/lint"])
    }

    func testPassesOrdinaryKillsAndAnchoredPatterns() throws {
        try assertPasses([
            "kill 1234", "kill -9 1234", "pkill -f '\\.build/.*/ZenTerm$'", "pgrep -f ZenTerm",
            "kill $(pgrep -f '\\.build/.*/ZenTerm$')", "pkill node",
            #"kill "$(pgrep -f '\.build/.*/ZenTerm$')""#,
        ])
    }

    func testPassesOrdinaryCommits() throws {
        try assertPasses([
            "git commit -m 'Add x'", "git commit -am 'fix -n thing'", "git commit -m 'use --no-verify'",
            "git commit -m n", "git log -n 3", "git commit --amend --no-edit",
            "git log --grep commit -n 3", "git -c user.name=x commit -m y", "git commit -am '-n'",
            "git commit -m 'Document $(git commit -n)'", "kill 1234; pgrep -f '\\.build/.*/ZenTerm$'",
            "cat <<'EOF' > f\ngit commit -n\npkill ZenTerm\nEOF",
            "git commit -m \"$(cat <<'EOF'\nmessage with -n\nEOF\n)\"",
        ])
    }

    func testIgnoresOtherToolsAndUnparsableInput() throws {
        XCTAssertEqual(try run(["pkill ZenTerm"], tool: "Edit").map(\.status), [0])
        XCTAssertEqual(try run(["echo 'unterminated"]).map(\.status), [0])
    }

    func testSettingsWireTheHookToBash() throws {
        let data = try Data(contentsOf: Self.repoRoot.appendingPathComponent(".claude/settings.json"))
        let settings = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let hooks = try XCTUnwrap(settings["hooks"] as? [String: Any])
        let entries = try XCTUnwrap(hooks["PreToolUse"] as? [[String: Any]])
        let entry = try XCTUnwrap(entries.first { $0["matcher"] as? String == "Bash" })
        let commands = try XCTUnwrap(entry["hooks"] as? [[String: Any]]).compactMap { $0["command"] as? String }
        XCTAssertTrue(commands.contains { $0.hasSuffix(".claude/hooks/refuse-loose-bash.py") })
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: Self.hook.path))
    }

    private func runHook(command: String) throws -> Int32 {
        let process = Process()
        process.executableURL = Self.hook
        let input = Pipe()
        process.standardInput = input
        process.standardError = Pipe()
        process.standardOutput = Pipe()
        try process.run()
        input.fileHandleForWriting.write(Data(try Self.payload(tool: "Bash", command: command).utf8))
        try input.fileHandleForWriting.close()
        process.waitUntilExit()
        return process.terminationStatus
    }
}
