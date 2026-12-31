import Foundation
import Testing
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct ToolFloatConfigTests {
    private func float(_ line: String) -> ToolFloat? {
        LoadedConfig(reading: "float = title:x command:c key:cmd+shift+y \(line)\n").floats.first
    }

    @Test func aMinimalLineUsesTheDefaults() {
        #expect(
            float("")
                == ToolFloat(
                    id: "x", order: 0, title: "x", icon: ToolFloatConfig.defaultIcon, command: "c", dir: nil,
                    widthFraction: ToolFloatConfig.defaultFraction, heightFraction: ToolFloatConfig.defaultFraction,
                    requiresGitRepo: false, persist: .ephemeral,
                    toggle: KeyChord(command: true, shift: true, key: "y")))
    }

    @Test func everyFieldReachesTheFloat() {
        var expected = ToolFloat(
            id: "monitor", order: 7, title: "Monitor", icon: "gauge", command: "btop --utf-force",
            dir: URL(fileURLWithPath: "/tmp/my notes").standardizedFileURL, widthFraction: 0.5, heightFraction: 0.6,
            requiresGitRepo: true, persist: .directory, toggle: KeyChord(command: true, shift: true, key: "y"))
        expected.showsInToolbar = false

        #expect(
            float(
                "title:Monitor order:7 icon:gauge command:\"btop --utf-force\" dir:\"/tmp/my notes\" width:0.5 "
                    + "height:0.6 git:true persist:dir toolbar:false") == expected)
    }

    @Test(arguments: [
        ("persist:none", ToolFloat.Persistence.ephemeral), ("persist:dir", .directory), ("persist:window", .window),
    ])
    func eachPersistWordIsItsOwnMode(_ field: String, _ mode: ToolFloat.Persistence) {
        #expect(float(field)?.persist == mode)
    }

    @Test(arguments: ["~/notes", "~root/notes", "~root"])
    func aDirExpandsTheHomeFolderItNames(_ dir: String) {
        let expanded = NSString(string: dir).expandingTildeInPath
        #expect(float("dir:\(dir)")?.dir?.path == expanded)
        #expect(ToolFloatConfig.resolveDir(dir)?.path == expanded)
    }
}
