import AppKit
import AppLog
import CoreText

/// Chrome that draws terminal text needs its own copy: the JetBrains Mono inside libghostty is invisible to AppKit.
enum TerminalFont {
    private static let bundledFamily = "JetBrains Mono"

    static func registerBundled() {
        guard
            let url = ZenTermResources.bundle.url(
                forResource: "JetBrainsMono-Variable", withExtension: "ttf", subdirectory: "Resources/Fonts")
        else { return Log.error("the bundled terminal font is missing", category: .config) }
        var error: Unmanaged<CFError>?
        guard !CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) else { return }
        guard let failure = error?.takeRetainedValue(), !isAlreadyRegistered(failure) else { return }
        Log.error("the bundled terminal font did not register: \(failure)", category: .config)
    }

    static func resolve(_ family: String, size: CGFloat) -> NSFont {
        NSFont(name: family, size: size) ?? NSFont(name: bundledFamily, size: size)
            ?? .monospacedSystemFont(ofSize: size, weight: .regular)  // swiftlint:disable:this untokened_font
    }

    private static func isAlreadyRegistered(_ error: CFError) -> Bool {
        CFErrorGetCode(error) == CTFontManagerError.alreadyRegistered.rawValue
    }
}
