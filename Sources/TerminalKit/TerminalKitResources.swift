import Foundation

enum TerminalKitResources {
    // Hand-kept because asking `Bundle.module` for it can `fatalError` in a packaged app.
    static let bundleName = "ZenTerm_TerminalKit"

    static let bundle: Bundle = Bundle.zenResourceBundle(named: bundleName, fallback: .module)

    // libghostty's `GHOSTTY_RESOURCES_DIR`, with `terminfo` beside it as in Ghostty.app; nil when not staged.
    static var ghosttyResourcesPath: String? {
        guard let dir = bundle.resourceURL?.appendingPathComponent("ghostty-resources/ghostty").path,
            FileManager.default.fileExists(atPath: dir)
        else { return nil }
        return dir
    }

    // The no-op cursor shader an unfocused surface runs; nil leaves the surface shader-less.
    static var passthroughShaderPath: String? {
        bundle.url(forResource: "passthrough", withExtension: "glsl")?.path
    }
}
