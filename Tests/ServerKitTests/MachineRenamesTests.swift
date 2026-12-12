import Foundation
import Testing
import ZenTermTestSupport

@testable import ServerKit
@testable import TerminalKit

@Suite(.leakChecked)
@MainActor
struct MachineRenamesTests {
    private func machine(_ id: String, _ name: String) -> Machine { Machine(id: id, name: name, state: .connected) }

    @Test func aRenamedMachinesAddressesTakeItsNewName_andOthersKeepTheirs() {
        let renames = MachineRenames(
            from: [machine("1", "air"), machine("2", "pro")], to: [machine("1", "laptop"), machine("2", "pro")])

        #expect(renames.renamed("air/t7") == "laptop/t7")
        #expect(renames.renamed("pro/t7") == nil)
        #expect(renames.renamed("t7") == nil)
        #expect(renames.renamingKeys(["air/t1": 1, "t2": 2]) == ["laptop/t1": 1, "t2": 2])
    }

    @Test func twoMachinesSwappingNames_eachTakeTheOthers() {
        let renames = MachineRenames(
            from: [machine("1", "air"), machine("2", "pro")], to: [machine("1", "pro"), machine("2", "air")])

        #expect(renames.renamingKeys(["air/t1": 1, "pro/t1": 2]) == ["pro/t1": 1, "air/t1": 2])
    }

    @Test func aMachineAddedOrRemoved_isNoRename() {
        #expect(MachineRenames(from: [machine("1", "air")], to: [machine("2", "air")]).isEmpty)
        #expect(MachineRenames(from: [], to: [machine("1", "air")]).isEmpty)
    }

    @Test func theServerReportsAddressesChangedWhenAMachineIsRenamed_andNotForAStateChange() {
        let server = TerminalServer(executable: URL(fileURLWithPath: "/usr/bin/false"), session: nil)
        var reports = 0
        server.onAddressesChanged = { reports += 1 }
        server.machinesChanged([ServerMachine(id: "1", name: "air", state: "connected")], at: 0)
        server.machinesChanged([ServerMachine(id: "1", name: "air", state: "unreachable")], at: 0)
        #expect(reports == 0)

        server.machinesChanged([ServerMachine(id: "1", name: "laptop", state: "unreachable")], at: 0)
        #expect(reports == 1)
    }

    @Test func aRemoteTerminalsKey_isItsMachinesID_andAnyOtherAddressIsItsOwnKey() {
        let server = TerminalServer(executable: URL(fileURLWithPath: "/usr/bin/false"), session: nil)
        server.machinesChanged([ServerMachine(id: "1", name: "air", state: "connected")], at: 0)

        #expect(server.terminalKey("air/t7") == "1/t7")
        #expect(server.terminalKey("t7") == "t7")
        #expect(server.terminalKey("pro/t7") == "pro/t7")
    }

    @Test func aRenameWhileAKillWaits_killsByTheMachinesID_andClearsTheNewAddressWhenItEnds() async {
        let server = TerminalServer(executable: URL(fileURLWithPath: "/usr/bin/false"), session: nil)
        server.machinesChanged([ServerMachine(id: "1", name: "air", state: "connected")], at: 0)
        var killed: [String] = []
        var release: CheckedContinuation<Void, Never>?
        server.killForTesting = { key, _ in
            killed.append(key)
            await withCheckedContinuation { release = $0 }
            return true
        }

        server.end("air/t7", by: .agent)
        await waitUntil("the kill to start") { release != nil }
        server.machinesChanged([ServerMachine(id: "1", name: "laptop", state: "connected")], at: 0)
        #expect(server.isWithheld("laptop/t7"))
        release?.resume()

        await waitUntil("the kill to clear its entry") { !server.isWithheld("laptop/t7") }
        #expect(killed == ["1/t7"])
    }

    @Test func aRenameBetweenTheRelaunchReads_listsTheTerminalsAgain_underTheNameTheServerAnswersToNow() async throws {
        var name = "air"
        var reads: [String] = []
        let (listed, machines, renames) = try await TerminalServer.listedTogether(
            terminals: {
                reads.append("\(name)/t7")
                if reads.count == 1 { name = "laptop" }
                return reads.last!
            },
            machines: { [ServerMachine(id: "1", name: name, state: "connected")] })

        #expect(listed == "laptop/t7")
        #expect(machines?.map(\.name) == ["laptop"])
        #expect(reads == ["air/t7", "laptop/t7"])
        #expect(renames.isEmpty)
    }

    @Test func aRenameAtEveryRelaunchRead_movesTheLastListingToTheFinalNames_ratherThanFailing() async throws {
        var reads = 0
        let (listed, machines, renames) = try await TerminalServer.listedTogether(
            terminals: { "m\(reads)/t7" },
            machines: {
                reads += 1
                return [ServerMachine(id: "1", name: "m\(reads)", state: "connected")]
            })

        #expect(machines?.map(\.name) == ["m4"])
        #expect(renames.renamed(listed) == "m4/t7")
    }

    @Test func aRenameMovesTheNewAddresssCachedForeground_overTheOldOne() {
        let server = TerminalServer(executable: URL(fileURLWithPath: "/usr/bin/false"), session: nil)
        server.machinesChanged([ServerMachine(id: "1", name: "air", state: "connected")], at: 0)
        let prompt = TerminalForeground(
            pid: 7, name: "sudo", argv: ["sudo"], cwd: "/", shell: false, passwordInput: true)
        server.foregroundChanged(
            "air/t7",
            TerminalForeground(
                pid: 6, name: "zsh", argv: ["zsh"], cwd: "/", shell: true, passwordInput: false))
        server.foregroundChanged("laptop/t7", prompt)

        server.machinesChanged([ServerMachine(id: "1", name: "laptop", state: "connected")], at: 0)

        #expect(server.foregroundForTesting("laptop/t7") == prompt)
    }

    @Test func aRunNamingItsMachineByID_runsOnTheID_andTakesTheFactsItsServerListsForIt_throughARename() {
        let server = TerminalServer(executable: URL(fileURLWithPath: "/usr/bin/false"), session: nil)
        let facts = ServerMachineFacts(home: "/home/deploy", shell: ["/usr/bin/zsh"], integration: "/home/deploy/zs")
        server.machinesChanged([ServerMachine(id: "1", name: "air", state: "connected", facts: facts)], at: 0)
        let config = TerminalSurfaceConfig(command: "/bin/zsh", workingDirectory: nil, machine: "1")
        server.machinesChanged([ServerMachine(id: "1", name: "laptop", state: "connected", facts: facts)], at: 0)

        let request = server.runRequest(running: "/bin/zsh", for: config, labels: [:])

        #expect(request.on == "1")
        #expect(request.environment["ZDOTDIR"] == "/home/deploy/zs/shell-integration/zsh")
    }

}
