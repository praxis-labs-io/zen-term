import ControlProtocol
import Foundation
import TerminalKit
import Testing

@testable import ZenTerm

@Suite(.leakChecked, .scopedAppConfig)
struct MachineStepSectionTests {
    private let cli = FakeMachineCLI()
    private let logins = MachineLogins(after: { _, _ in })
    private static let refused = MachineRefused(kind: "unreachable", message: "Connection refused")

    private func machine(_ target: String, _ state: TerminalKit.Machine.State = .connected) -> TerminalKit.Machine {
        TerminalKit.Machine(id: "id-\(target)", name: target, state: state, target: target)
    }

    private func add(_ target: String, run count: Int = 1) async -> MachineSetup {
        let setup = MachineSetup(job: .add(target: target, name: nil), runner: cli.runner, logins: logins) { _ in nil }
        setup.start()
        await cli.begun(count)
        return setup
    }

    private func entry(_ add: MachineSetup, listed: TerminalKit.Machine? = nil) throws -> MachineStepEntry {
        try #require(MachineStepEntry(add, machine: listed))
    }

    @Test func addedMachinesComeFirst_inTheOrderGiven_withTheirSidebarStateAndNoAdd() {
        let sections = MachineStepSection.list(
            machines: [machine("mini"), machine("desk", .needsLogin), machine("lab", .connecting)],
            hosts: ["box"], adds: [])

        #expect(sections.map(\.caption) == ["Your machines", "From your SSH config"])
        let yours = sections[0].entries
        #expect(yours.map(\.title) == ["mini", "desk", "lab"])
        #expect(yours.map(\.word?.text) == ["Connected", "Needs Login", "Connecting"])
        #expect(yours.map(\.note?.text) == [nil, "Log in to reach its workspaces.", nil])
        #expect(yours.allSatisfy { $0.action == nil }, "showing a machine never offers to add or reconnect it")
        #expect(sections[1].entries.map(\.action) == [.add(target: "box")])
    }

    @Test func aHostAddedWhileTheStepIsOpen_keepsItsPlaceAndLosesItsAdd() {
        let sections = MachineStepSection.list(machines: [machine("air")], hosts: ["box", "air"], adds: [])
        #expect(sections.map(\.caption) == ["From your SSH config"])
        #expect(sections[0].entries.map(\.title) == ["box", "air"])
        #expect(sections[0].entries.map(\.action) == [.add(target: "box"), nil])
    }

    @Test func addingByAddress_isOffered_onlyOnceTheHostsAreKnownToBeNone() {
        func actions(_ hosts: [String]?) -> [MachineStepEntry.Action?] {
            MachineStepSection.list(machines: [], hosts: hosts, adds: []).flatMap(\.entries).map(\.action)
        }
        #expect(actions(nil).isEmpty)
        #expect(actions([]) == [.enterAddress])
        #expect(actions(["box"]) == [.add(target: "box")])
    }

    @Test func anAddInProgress_takesItsHostsRow_andOneByAddressGetsItsOwn() async throws {
        let box = await add("box", run: 1)
        let typed = await add("me@far", run: 2)
        let named = MachineStepSection.list(machines: [], hosts: ["box", "air"], adds: [box])
        #expect(named.flatMap(\.entries).map(\.title) == ["box", "air"])
        #expect(named[0].entries[0].word == .adding)
        #expect(named[0].entries[0].action == nil)

        let byAddress = MachineStepSection.list(machines: [], hosts: [], adds: [typed])
        #expect(byAddress.flatMap(\.entries).map(\.title) == ["me@far", "Add a machine"])
        for target in ["box", "me@far"] { cli.finish(target, .failure(CancellationError())) }
    }

    @Test func connectionErrorsSuggestWhatToCheck() {
        for (reason, hint) in [
            ("ssh: Could not resolve hostname boox", "Check the address."),
            ("ssh: connect to host box port 22: Operation timed out", "Check your network."),
            ("me@host: Permission denied (publickey).", "Check your username or SSH key."),
            ("unexpected response", "Show details to see why."),
        ] {
            #expect(MachineStepEntry.connectionProblem(reason).hasSuffix(hint))
        }
    }

    @Test func aFailureAndACancelledAddOfferTheirOriginalTargetsForEditing() async throws {
        let failed = await add("box", run: 1)
        cli.finish(.failure(Self.refused))
        await failed.nextChange()
        #expect(try entry(failed).note == .init(text: "Connection refused. Check the port.", tone: .warning))
        #expect(try entry(failed).details == "Connection refused")
        #expect(try entry(failed).action == .edit(MachineAdd(target: "box")))

        let cancelled = await add("air", run: 2)
        cancelled.cancel()
        #expect(try entry(cancelled).note == .init(text: "Cancelled", tone: .muted))
        #expect(try entry(cancelled).action == .edit(MachineAdd(target: "air")))
        #expect(try entry(cancelled, listed: machine("air")).action == nil, "it was added after all")
        cli.finish(.failure(CancellationError()))
    }

    @Test func aFinishedAdd_isConnected_andKeepsWhatItsMachineNeedsOnceListed() async throws {
        let setup = await add("box")
        cli.finish(
            .success(
                AddedMachine(
                    name: "box", target: "box", os: "linux", keepsRunningAfterLogout: false, lingerUser: "me")))
        await setup.nextChange()
        for listed in [nil, machine("box")] {
            let shown = try entry(setup, listed: listed)
            #expect(shown.word == .state(.connected))
            #expect(shown.note?.text.contains("sudo loginctl enable-linger -- me") == true)
            #expect(shown.action == .copy(command: "sudo loginctl enable-linger -- me"))
        }
        let offline = try entry(setup, listed: machine("box", .unreachable))
        #expect(offline.note?.text == "ZenTerm can't reach it.")
        #expect(offline.action == nil, "the command it would copy is not on screen")
    }

    @Test func withNoServer_onlyRowsThatConnectAreOff_andSayWhy() {
        let sections = MachineStepSection.list(machines: [], hosts: ["box"], adds: [])
        let pending = sections[0].withoutServer(because: nil).entries[0]
        #expect(!pending.isEnabled)
        #expect(pending.note == nil)
        let gone = sections[0].withoutServer(because: "It isn't running.").entries[0]
        #expect(!gone.isEnabled)
        #expect(gone.note == .init(text: "It isn't running.", tone: .warning))
        let had = MachineStepSection.list(machines: [machine("mini")], hosts: ["box"], adds: [])[0]
        #expect(had.withoutServer(because: "It isn't running.") == had)
    }
}
