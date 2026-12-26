import Testing

@testable import ZenTerm

@Suite(.leakChecked)
struct FontFamilyCatalogTests {
    private func choices(current: String, missing: Set<String> = []) -> [FontFamilyCatalog.Choice] {
        FontFamilyCatalog.choices(
            installed: ["Menlo", "Built In", "Andale Mono"], current: current, builtIn: "Built In",
            resolves: { !missing.contains($0) })
    }

    @Test func listsTheDefaultOnceInAlphabeticalOrder() {
        #expect(
            choices(current: "Menlo") == [
                .init(family: "Andale Mono", note: nil), .init(family: "Built In", note: "Default"),
                .init(family: "Menlo", note: nil),
            ])
    }

    @Test func keepsAConfiguredFontThatIsNotListed() {
        let listed = choices(current: "Gone Mono", missing: ["Gone Mono"])
        #expect(listed[2] == .init(family: "Gone Mono", note: "Not Installed"))
        #expect(FontFamilyCatalog.index(of: "Gone Mono", in: listed) == 2)
    }

    @Test func neverMarksAListedFontAsNotInstalled() {
        #expect(choices(current: "Menlo", missing: ["Menlo"]).allSatisfy { $0.note != "Not Installed" })
    }

    @Test func matchesAConfiguredFamilyInAnyCase() {
        let listed = choices(current: "menlo")
        #expect(listed.count == 3)
        #expect(FontFamilyCatalog.index(of: "menlo", in: listed) == 2)
    }
}
