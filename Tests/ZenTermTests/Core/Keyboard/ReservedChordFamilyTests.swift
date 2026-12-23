import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct ReservedChordFamilyTests {
    @Test func everyFamilyListsChordsThatNameItBack() {
        for family in ReservedChord.Family.allCases {
            #expect(!family.chords.isEmpty, "\(family) lists no chord")
            for chord in family.chords {
                #expect(chord.family == family, "\(chord.actionToken)")
            }
        }
    }

    @Test func everyActionIsListedOnce() {
        let tokens = ReservedChord.everyAction.map(\.actionToken)

        #expect(tokens.count == Set(tokens).count)
    }

    @Test func everyActionTokenNamesItsActionBack() {
        for chord in ReservedChord.everyAction {
            #expect(ReservedChord(token: chord.actionToken) == chord, "\(chord.actionToken)")
        }
    }

    @Test func aUserDefinedFloatIsNotEditableInSettings() {
        #expect(ReservedChord.toggleToolFloat(ToolFloat.scratch.id).isEditableInSettings)
        #expect(!ReservedChord.toggleToolFloat("btop").isEditableInSettings)
        #expect(ReservedChord.toggleToolFloat("btop").surfaces.contains(.palette))
    }

    @Test func theDirectMovesAPaneInScratchTakesRunWhileItShows() {
        let moves = ReservedChord.everyAction.filter(\.movesShownScratch)
        #expect(
            moves.map(\.actionToken).sorted() == [
                "move_pane_to_float", "move_pane_to_layout", "move_pane_to_scratch",
            ])
    }
}
