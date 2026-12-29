import Foundation
import TerminalKit
import Testing
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct CommandParityRegistryTests {
    @Test func everyReservedChordAndCatalogCommandHasAParityEntry() {
        let chords = ReservedChord.Family.allCases.flatMap(\.chords) + [.toggleToolFloat("lazygit")]
        for chord in chords {
            let entry = commandParityForToken(token: chord.actionToken)
            #expect(entry != nil, "missing Linux parity entry for \(chord.actionToken)")
        }

        let machines = [
            TerminalKit.Machine(id: "m1", name: "air", state: .unreachable),
            TerminalKit.Machine(id: "m2", name: "box", state: .needsLogin),
            TerminalKit.Machine(id: "m3", name: "dev", state: .needsUpdate),
        ]
        let catalogCommands =
            CommandCatalog.commands(
                tabCount: 9, workspaceCount: 9, keepAwakeIsOn: false, agentsWorking: true, machines: machines)
            + CommandCatalog.commands(
                tabCount: 9, workspaceCount: 9, keepAwakeIsOn: true, agentsWorking: false, machines: machines)
        for command in catalogCommands {
            let token = command.action.parityToken
            #expect(
                commandParityForToken(token: token) != nil,
                "missing Linux parity entry for catalog command \(token)")
        }

        let extraActions: [PaletteCommand.Action] = [
            .openPage(address: "https://example.com", placement: .newTab),
            .editToolFloat(.scratch),
            .setFavorite(.splitVertical, true),
        ]
        for action in extraActions {
            #expect(commandParityForToken(token: action.parityToken) != nil)
        }
    }

    @Test func registryNeverEntriesCarryNonEmptyReasons() {
        let entries = commandParityRegistry()
        #expect(!entries.isEmpty)
        for entry in entries where entry.state == .never {
            #expect(!(entry.reason ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }
}
