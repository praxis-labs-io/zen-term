import Foundation
import ServerTestSupport
import Testing
import ZenTermTestSupport

@testable import ServerKit

// Kept terminals the server loses with its holder, as a reboot loses them.
@MainActor
@Suite(.leakChecked, .serialized, ServerSuite.serverBuilt, .testServer)
final class KeptTerminalRecoveryTests: ServerSuite {
    private static let reporter = #"""
        #!/bin/sh
        report() {
            body="pid=$$:time=$(date +%s):$1"
            mac=$(printf '%s:%s' "$body" "$OSC7577_TOKEN" | shasum -a 256)
            printf '\033]7577;%s:mac=%s\033\\' "$body" "${mac%% *}"
        }
        encode() { printf '%s' "$1" | base64 | tr -d '\r\n'; }
        if [ "$1" = resumed ]; then
            echo "$2" > "$KEEP_TEST_PROOF"
            echo RESUMED-$((40 + 2))
        else
            report "argv=$(encode /bin/sh),$(encode "$0"),$(encode resumed),$(encode "two words")"
            echo REPORTED-$((40 + 2))
        fi
        read -r line
        """#

    private func text(of address: String) -> String {
        (try? root.hcJSON(["read", address, "--lines", "100"]))?["text"] as? String ?? ""
    }

    @Test func aProgramThatReportedAResumeCommand_isResumed() async throws {
        try root.setShell(#"["/bin/sh"]"#)
        let script = root.scratch.appendingPathComponent("reporter")
        try Data(Self.reporter.utf8).write(to: script)
        let proof = root.scratch.appendingPathComponent("proof")
        let kept = try await connection.run(
            TerminalRunRequest(
                argv: ["/bin/sh", script.path, "first"], cwd: root.scratch.path,
                environment: ["KEEP_TEST_PROOF": proof.path], labels: ["owner": "keep-tests"], keep: true))
        await waitUntil("the server to save the resume command", timeout: Self.serverTimeout) {
            (try? self.root.terminalsFile().contains("two words")) == true
        }

        try await loseProgram(of: kept.address)

        await waitUntil("the program to resume", timeout: Self.serverTimeout) {
            self.text(of: kept.address).contains("RESUMED-42")
        }
        #expect((try? String(contentsOf: proof, encoding: .utf8)) == "two words\n")
    }
}
