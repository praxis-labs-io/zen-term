import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct TabStartFolderConfigTests {
    private func parse(_ text: String) -> GeneralConfig {
        GeneralConfigParser.parse(text, fallback: .builtIn)
    }

    @Test(arguments: [
        ("", true),
        ("tab-workspace-cwd = false\n", false),
        ("tab-inherit-cwd = true\n", false),
        ("tab-inherit-cwd = false\n", false),
        ("tab-inherit-cwd = maybe\n", true),
        ("tab-workspace-cwd = true\ntab-inherit-cwd = true\n", true),
        ("tab-inherit-cwd = true\ntab-workspace-cwd = true\n", true),
    ])
    func aTabStartsInItsWorkspace_unlessTheConfigChoseAStartDirectoryAlone(_ text: String, _ starts: Bool) {
        #expect(parse(text).tabStartsInWorkspace == starts)
    }
}
