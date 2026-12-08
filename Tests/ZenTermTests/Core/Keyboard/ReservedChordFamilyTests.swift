import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct ReservedChordFamilyTests {
    @Test func everyFamilyListsChordsThatNameItBack() {
        for family in KeyInterceptor.ReservedChord.Family.allCases {
            #expect(!family.chords.isEmpty, "\(family) lists no chord")
            for chord in family.chords {
                #expect(chord.family == family, "\(chord.actionToken)")
            }
        }
    }

    @Test func everyActionIsListedOnce() {
        let tokens = KeyInterceptor.ReservedChord.everyAction.map(\.actionToken)

        #expect(tokens.count == Set(tokens).count)
    }

    @Test func aUserDefinedFloatIsNotEditableInSettings() {
        #expect(KeyInterceptor.ReservedChord.toggleToolFloat(ToolFloat.scratch.id).isEditableInSettings)
        #expect(!KeyInterceptor.ReservedChord.toggleToolFloat("btop").isEditableInSettings)
        #expect(KeyInterceptor.ReservedChord.toggleToolFloat("btop").surfaces.contains(.palette))
    }
}
