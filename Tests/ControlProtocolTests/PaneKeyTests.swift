import ControlProtocol
import XCTest

final class PaneKeyTests: XCTestCase {
    func test_everyKeyGoesByTheNameItParsesFrom() throws {
        let names = [
            "enter", "escape", "tab", "shift-tab", "backspace", "space", "up", "down", "left", "right", "home", "end",
            "pageup", "pagedown", "ctrl-a", "ctrl-z", "a", "alt-x", "f5", "shift-a", "7", "delete", "insert",
        ]
        for name in names {
            let key = try XCTUnwrap(PaneKey(name: name), name)
            XCTAssertEqual(key.name, name)
            XCTAssertEqual(PaneKey(name: key.name), key, name)
        }
    }

    func test_zenServerNamesAKeyWithPlusBetweenItsModifierAndKey() throws {
        XCTAssertEqual(try key("shift-tab").serverName, "shift+tab")
        XCTAssertEqual(try key("ctrl-c").serverName, "ctrl+c")
        XCTAssertEqual(try key("escape").serverName, "escape")
        XCTAssertEqual(try key("pagedown").serverName, "pagedown")
        XCTAssertEqual(try key("a").serverName, "a")
        XCTAssertEqual(try key("alt-x").serverName, "alt+x")
        XCTAssertEqual(try key("f5").serverName, "f5")
        XCTAssertEqual(try key("shift-a").serverName, "shift+a")
        XCTAssertEqual(try key("ctrl--").serverName, "ctrl+-")
        XCTAssertEqual(try key("-").serverName, "-")
    }

    func test_acceptsTheBasesAndModifiersTheServerEncodes() throws {
        let bases = [
            "a", "z", "0", "9", "`", "\\", "[", "]", ",", "=", "-", ".", "'", ";", "/", "backslash", "backspace",
            "enter", "return", "space", "tab", "delete", "del", "end", "home", "insert", "pagedown", "pgdn", "pageup",
            "pgup", "down", "left", "right", "up", "esc", "escape", "f1", "f12", "f01",
        ]
        for name in bases {
            XCTAssertEqual(try key(name).serverName, name, name)
        }
        for word in ["backslash", "insert", "pgdn", "escape", "ctrl-c", "cmd and super"] {
            XCTAssertTrue(PaneKey.grammar.contains(word), word)
        }
        for modifier in ["ctrl", "control", "alt", "meta", "opt", "shift"] {
            XCTAssertEqual(try key("\(modifier)-a").serverName, "\(modifier)+a", modifier)
        }
        XCTAssertEqual(try key("ctrl-alt-shift-f5").serverName, "ctrl+alt+shift+f5")
        XCTAssertEqual(try key("ctrl-1").serverName, "ctrl+1")
        XCTAssertEqual(try key("shift-,").serverName, "shift+,")
    }

    func test_rejectsANameTheServerWouldReject_andCmdAndSuper() {
        for name in ["ctrl-", "ctrl-ab", "ctrl-C", "Enter", "ctrl+c", "", "f13", "f0", "A", "hello", "+", "ff"] {
            XCTAssertNil(PaneKey(name: name), name)
            XCTAssertTrue(PaneKey.rejection(of: name)?.contains("is not a key") == true, name)
        }
        for name in ["cmd-c", "super-x", "cmd", "super", "shift-cmd-a"] {
            XCTAssertNil(PaneKey(name: name), name)
            XCTAssertTrue(PaneKey.rejection(of: name)?.contains("does not reach a pane") == true, name)
        }
        XCTAssertNil(PaneKey(name: "hyper-x"))
        XCTAssertTrue(PaneKey.rejection(of: "hyper-x")?.contains("hyper is not a modifier") == true)
        XCTAssertNil(PaneKey.rejection(of: "alt-x"))
    }

    private func key(_ name: String, file: StaticString = #filePath, line: UInt = #line) throws -> PaneKey {
        try XCTUnwrap(PaneKey(name: name), name, file: file, line: line)
    }
}
