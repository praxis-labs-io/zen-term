import ServerKit
import Testing
import ZenTermTestSupport

@testable import zen

@Suite(.leakChecked)
struct KeptBashRunTests {
    @Test(arguments: [
        ("/bin/bash", "linux", true),
        ("/opt/homebrew/bin/bash", "macos", true),
        ("/bin/bash", "macos", false),
    ])
    func keptRunReturnsToBashForItsMachine(shell: String, os: String, integrated: Bool) throws {
        let machine = ServerMachine(
            id: "remote", name: "box", state: "connected",
            facts: ServerMachineFacts(home: "/home/user", shell: [shell], integration: "/opt/ghostty", os: os))
        let panes = ServerPanes(
            terminals: [],
            live: ServerLayout(terminals: [], machines: [machine], documents: [], caller: nil, core: nil))
        let command = PaneRunPlan.Options(command: "true", keep: true, machine: "box")

        let run = try PaneRunPlan.make(command, target: nil, in: panes, launch: .on(machine))
        let script = try #require(run.request.argv.last)

        #expect(Array(run.request.argv.dropLast()) == [shell, "-l", "-i", "-c"])
        #expect(run.request.environment["GHOSTTY_RESOURCES_DIR"] == "/opt/ghostty")
        #expect(run.request.environment["ENV"] == nil)
        #expect(run.request.labels[ServerLabel.kept] == "true")
        #expect(script.hasSuffix("exec \(shell) -l -i"))
        #expect(script.contains("exec \(shell) --posix -l -i") == integrated)
        #expect(script.contains("export GHOSTTY_BASH_INJECT=1;") == integrated)
        #expect(script.contains(#"GHOSTTY_BASH_ENV="${ENV-}""#) == integrated)
        #expect(script.contains(#"$GHOSTTY_RESOURCES_DIR/shell-integration/bash/ghostty.bash"#) == integrated)
    }
}
