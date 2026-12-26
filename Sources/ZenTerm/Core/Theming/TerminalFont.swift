import AppKit
import AppLog
import CoreText

/// Chrome that draws terminal text needs its own copies: the fonts inside libghostty are invisible to AppKit.
enum TerminalFont {
    private static let textFamily = "JetBrains Mono"
    private static let symbolsFamily = "Symbols Nerd Font"

    static func registerBundled() {
        for file in ["JetBrainsMono-Variable", "SymbolsNerdFont-Regular"] { register(file) }
    }

    static func resolve(_ family: String, size: CGFloat) -> NSFont {
        let font =
            NSFont(name: family, size: size) ?? NSFont(name: textFamily, size: size)
            ?? .monospacedSystemFont(ofSize: size, weight: .regular)  // swiftlint:disable:this untokened_font
        let symbols = NSFontDescriptor(fontAttributes: [.family: symbolsFamily])
        return NSFont(descriptor: font.fontDescriptor.addingAttributes([.cascadeList: [symbols]]), size: size) ?? font
    }

    private static func register(_ file: String) {
        guard
            let url = ZenTermResources.bundle.url(
                forResource: file, withExtension: "ttf", subdirectory: "Resources/Fonts")
        else { return Log.error("the bundled font \(file) is missing", category: .config) }
        var error: Unmanaged<CFError>?
        guard !CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) else { return }
        guard let failure = error?.takeRetainedValue(), !isAlreadyRegistered(failure) else { return }
        Log.error("the bundled font \(file) did not register: \(failure)", category: .config)
    }

    private static func isAlreadyRegistered(_ error: CFError) -> Bool {
        CFErrorGetCode(error) == CTFontManagerError.alreadyRegistered.rawValue
    }
}
