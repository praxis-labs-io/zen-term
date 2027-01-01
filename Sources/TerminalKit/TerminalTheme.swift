import CoreGraphics
import ZenTermCore

/// What a terminal draws with: the config's font and the theme's colors.
public struct TerminalTheme: Sendable, Equatable {
    public var fontName: String
    public var fontSize: CGFloat
    public var colors: TerminalColors

    public init(fontName: String, fontSize: CGFloat, colors: TerminalColors) {
        self.fontName = fontName
        self.fontSize = fontSize
        self.colors = colors
    }
}
