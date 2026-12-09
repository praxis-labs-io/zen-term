import AppKit
import Testing
import ZenTermTestSupport

@testable import TerminalKit
@testable import ZenTerm

@Suite(.leakChecked, .serialized)
@MainActor
final class BackendShadowTests {
    isolated deinit {
        KeyboardLayout.layoutOverrideForTesting = nil
    }

    private func keymapRebindingNavUp() -> [Chord: KeyInterceptor.ReservedChord] {
        keymapRebinding(.navUp, to: Chord(control: true, key: "k"))
    }

    private func keymapRebindingClosePane() -> [Chord: KeyInterceptor.ReservedChord] {
        keymapRebinding(.closePane, to: Chord(control: true, key: "w"))
    }

    private func keymapRebinding(
        _ action: KeyInterceptor.ReservedChord, to chord: Chord
    ) -> [Chord: KeyInterceptor.ReservedChord] {
        KeymapAssembler.assemble(
            floats: [], keybinds: [.bind(chord, action)],
            canType: { _ in true }, protected: { [] }, menuOwner: { _ in nil }
        ).map
    }

    private func probe(_ d: ChordDisposition) -> @MainActor (TerminalKey) -> ChordDisposition {
        let canary = BackendShadow.canary
        return { $0 == canary ? .claims : d }
    }

    @Test func aBackendThatAnswersNothingIsNotACleanConfig() {
        KeyboardLayout.layoutOverrideForTesting = { _ in [40: "k", 17: "t"] }

        #expect(BackendShadow.check(assembled: keymapRebindingNavUp(), probe: { _ in .ignores }) == .backendSilent)
    }

    @Test func aRebindHandsTheActionsOldChordToTheBackend() {
        KeyboardLayout.layoutOverrideForTesting = { _ in [40: "k", 17: "t"] }

        let finding = BackendShadow.check(
            assembled: keymapRebindingNavUp(), probe: probe(.claims))

        guard case .freed(let freed) = finding else {
            Issue.record("\(finding)")
            return
        }
        #expect(Set(freed.map(\.chord)) == [Chord(command: true, option: true, key: "↑")])
        #expect(freed.allSatisfy { $0.action == .navUp && $0.disposition == .claims })
    }

    @Test func aConfigThatRebindsNothingHandsOverNothing() {
        let assembled = KeymapAssembler.assemble(
            floats: [], keybinds: [], canType: { _ in true }, protected: { [] },
            menuOwner: { _ in nil }
        ).map

        #expect(BackendShadow.check(assembled: assembled, probe: probe(.claims)) == .freed([]))
    }

    @Test func aFreedChordTheBackendIgnoresIsNotReported() {
        KeyboardLayout.layoutOverrideForTesting = { _ in [40: "k", 17: "t"] }

        #expect(BackendShadow.check(assembled: keymapRebindingNavUp(), probe: probe(.ignores)) == .freed([]))
    }

    @Test func aFreedChordThisLayoutCannotTypeIsNotReported() {
        KeyboardLayout.layoutOverrideForTesting = { _ in [17: "t"] }

        #expect(BackendShadow.check(assembled: keymapRebindingClosePane(), probe: probe(.claims)) == .freed([]))
    }

    @Test func theLineNamesTheChordThatFellThroughAndTheOneTheActionMovedTo() {
        let freed = BackendShadow.FreedChord(
            chord: Chord(command: true, key: "k"), action: .navUp, disposition: .mayClaim)

        #expect(
            BackendShadow.line(for: freed, in: keymapRebindingNavUp())
                == "Keymap: nav_up moved to ctrl+k, so cmd+k now falls through. The backend takes it when "
                + "its own action applies, and otherwise lets it through.")
    }

    @Test func theLineSaysSoWhenTheActionWasLeftWithNoChordAtAll() {
        let freed = BackendShadow.FreedChord(
            chord: Chord(command: true, key: "k"), action: .navUp, disposition: .claims)

        #expect(
            BackendShadow.line(for: freed, in: [:])
                == "Keymap: nav_up has no shortcut, so cmd+k now falls through. The backend takes it, so "
                + "it never reaches the program.")
    }

    @Test func aBackendWithNoKeymapIgnoresEverything() {
        #expect(RecordingSurface().disposition(of: TerminalKey(keyCode: 40, modifiers: .command)) == .ignores)
    }
}
