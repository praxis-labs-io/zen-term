import Foundation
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

        let catalogCommands =
            CommandCatalog.commands(tabCount: 9, workspaceCount: 9, keepAwakeIsOn: false, agentsWorking: true)
            + CommandCatalog.commands(tabCount: 9, workspaceCount: 9, keepAwakeIsOn: true, agentsWorking: false)
        for command in catalogCommands {
            guard let chord = command.chord else { continue }
            #expect(
                commandParityForToken(token: chord.actionToken) != nil,
                "missing Linux parity entry for catalog command \(chord.actionToken)")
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
