import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct HomeFolderTests {
    @Test func aPathUnderHomeShortens_howeverEitherSpellsAnAccent() {
        let composed = "/Users/jos\u{e9}"
        let decomposed = "/Users/jose\u{301}"

        #expect(HomeFolder.abbreviating(decomposed + "/dev", home: composed) == "~/dev")
        #expect(HomeFolder.abbreviating(composed, home: decomposed) == "~")
        #expect(HomeFolder.abbreviating("/Users/jose/dev", home: composed) == "/Users/jose/dev")
    }

    @Test func theRestOfThePathKeepsItsOwnSpelling() {
        let written = HomeFolder.abbreviating("/Users/ada/cafe\u{301}", home: "/Users/ada")

        #expect(Array(written.unicodeScalars) == Array("~/cafe\u{301}".unicodeScalars))
    }
}
