import Testing

@testable import ZenTerm

@MainActor
@Suite(.leakChecked)
struct MachineKindTests {
    @Test func aName_picksItsKindsGlyph_andAnUnknownNameIsAServer() {
        #expect(MachineKind(name: "omakase-air").mark == "laptop")
        #expect(MachineKind(name: "studio").mark == "monitor")
        #expect(MachineKind(name: "home-nas").mark == "hard-drive")
        #expect(MachineKind(name: "pi-zero").mark == "cpu")
        #expect(MachineKind(name: "build-box").mark == "server")
    }

    @Test func everyKindsGlyph_shipsInTheBundle() {
        for kind in [MachineKind.laptop, .desktop, .server, .drive, .board] {
            #expect(BrandMark.image(kind.mark) != nil, "\(kind.mark)")
        }
        #expect(BrandMark.image("layout-grid") != nil)
    }
}
