import Foundation
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
@Suite(.leakChecked)
struct MachineAppearanceTests {
    @Test func displayNameAndIconFollowMachineIDAcrossServerRenames() throws {
        let defaults = try TemporaryDefaults.make()
        let saved = MachineAppearance(name: "Work Mac", icon: "briefcase")
        saved.save("desk", defaults: defaults)
        let loaded = MachineAppearance.load("desk", defaults: defaults)
        #expect(loaded.title("renamed") == "Work Mac")
        #expect(loaded.icon == "briefcase")
        #expect(MachineAppearance.load(nil, defaults: defaults).title("local") == "local")
    }
}
