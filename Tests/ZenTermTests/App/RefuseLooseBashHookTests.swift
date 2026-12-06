import XCTest

final class RefuseLooseBashHookTests: XCTestCase {
    private static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private static let hook = repoRoot.appendingPathComponent(".claude/hooks/refuse-loose-bash.py")

    private func run(tool: String = "Bash", command: String) throws -> (status: Int32, stderr: String) {
        let payload: [String: Any] = [
            "session_id": "s1", "transcript_path": "/tmp/t.jsonl", "cwd": Self.repoRoot.path,
            "permission_mode": "default", "hook_event_name": "PreToolUse", "tool_name": tool,
            "tool_input": ["command": command, "description": "d"], "tool_use_id": "toolu_1",
        ]
        let process = Process()
        process.executableURL = Self.hook
        let input = Pipe()
        let error = Pipe()
        process.standardInput = input
        process.standardError = error
        process.standardOutput = Pipe()
        try process.run()
        input.fileHandleForWriting.write(try JSONSerialization.data(withJSONObject: payload))
        try input.fileHandleForWriting.close()
        let stderr = String(decoding: error.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return (process.terminationStatus, stderr)
    }

    private func assertRefused(_ commands: [String], naming names: [String], line: UInt = #line) throws {
        for command in commands {
            let result = try run(command: command)
            XCTAssertEqual(result.status, 2, command, line: line)
            for name in names {
                XCTAssertTrue(result.stderr.contains(name), "\(command): \(result.stderr)", line: line)
            }
        }
    }

    private func assertPasses(_ commands: [String], line: UInt = #line) throws {
        for command in commands {
            let result = try run(command: command)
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
        XCTAssertEqual(try run(tool: "Edit", command: "pkill ZenTerm").status, 0)
        XCTAssertEqual(try run(command: "echo 'unterminated").status, 0)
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
}
