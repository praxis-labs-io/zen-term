import Foundation
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
@Suite(.leakChecked)
struct MachineAppearanceTests {
    @Test func addingWithCapitalsKeepsTheNameAndIconOnThisMac() throws {
        let defaults = try TemporaryDefaults.make()
        MachineAppearance(name: "", icon: "briefcase").save("abc", defaults: defaults)
        let add = MachineAdd(target: "me@box", name: "Desk")
        let added = AddedMachine(id: "abc", name: "desk", target: add.target)
        MachineAppearance.remember(add, added: added, defaults: defaults)
        #expect(MachineAppearance.load("abc", defaults: defaults) == MachineAppearance(name: "Desk", icon: "briefcase"))
    }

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
