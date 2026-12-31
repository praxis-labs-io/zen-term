import AppKit
import Testing
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct LoadedConfigTests {
    @Test func anEmptyFileIsTheBuiltInConfig() {
        #expect(LoadedConfig(reading: "") == .builtIn)
    }

    @Test func aFloatReachesTheDockAndTheKeymap() {
        let config = LoadedConfig(reading: "float = title:Notes command:vim key:cmd+shift+y\n")

        #expect(config.floats.map(\.id) == ["notes"])
        #expect(config.keymap[KeyChord(command: true, shift: true, key: "y")] == .toggleFloat("notes"))
        #expect(config.diagnostics == [])
    }

    @Test(arguments: [
        ("font-size = big", ConfigWarning.Scope.setting(key: "font-size"), "font-size", "big isn't valid"),
        ("font-size = 99", .setting(key: "font-size"), "font-size", "99 → 32"),
        ("hide-toolbar-buttons = zoom", .setting(key: "hide-toolbar-buttons"), "hide-toolbar-buttons", "zoom ignored"),
        ("keybind = frobnicate=cmd+f", .keybindLine, "Shortcut", "couldn't be read"),
        ("float = title:Notes key:cmd+y", .toolFloat(label: "Notes"), "Notes", "missing command:"),
        ("float = command:vim key:cmd+y", .toolFloat(label: "a float line"), "a float line", "missing title:"),
        (
            "float = title:Scratch command:vim key:cmd+y", .toolFloat(label: "Scratch"), "Scratch",
            "scratch is reserved"
        ),
        (
            "float = title:\"My Notes\" command:vim key:cmd+shift+y width:w",
            .toolFloatField(id: "my-notes", label: "My Notes"), "My Notes", "width:w isn't valid"
        ),
    ])
    func aProblemBelongsToWhatItsLineNames(
        _ line: String, _ scope: ConfigWarning.Scope, _ title: String, _ detail: String
    ) throws {
        let warnings = LoadedConfig(reading: line).diagnostics

        #expect(warnings.map(\.scope) == [scope])
        let warning = try #require(warnings.first)
        #expect(warning.title == title)
        #expect(warning.detail == detail)
        guard case .reported(let words) = warning.problem else {
            Issue.record("the core words this problem")
            return
        }
        #expect([warning.headline, warning.message] == [words.headline, words.message])
    }

    @Test func theKeymapsProblemsFollowTheFiles() {
        let config = LoadedConfig(reading: "keybind = split_vertical=cmd+shift+p\nfont-size = 99\n")

        #expect(
            config.diagnostics.map(\.scope) == [
                .setting(key: "font-size"), .keybind(.command(.toggleCommandPalette)),
            ])
    }

    @Test func anActionOnlyLinuxHasCannotBeRead() {
        let config = LoadedConfig(
            reading: "keybind = copy_to_clipboard=cmd+shift+y\nkeybind = paste_from_clipboard=cmd+shift+u\n")

        #expect(config.diagnostics.map(\.scope) == [.keybindLine, .keybindLine])
        #expect(config.keymap == LoadedConfig.builtIn.keymap)
    }

    @Test func anAccentedNameIsOneAgentHoweverTheFileSpellsIt() {
        let config = LoadedConfig(reading: "agents = caf\u{E9}, cafe\u{301}\n")

        #expect(config.general.agents == ["caf\u{E9}"])
    }

    @Test(arguments: [(true, "bottom", true), (false, "bottom", false), (true, "top", true), (false, "top", true)])
    func aTabBarAtTheTop_keepsTheWindowButtons(_ chrome: Bool, _ position: String, _ shown: Bool) {
        let config = LoadedConfig(reading: "window-chrome = \(chrome)\ntab-bar-position = \(position)\n").general
        #expect(config.showsWindowButtons == shown)
        #expect(config.windowChrome == chrome, "the choice comes back with the tab bar at the bottom")
    }
}
