import SwiftUI

/// ZenTerm's colors on the Mac. No view names a color of its own.
struct Theme: Decodable, Equatable, Sendable {
    let isDark: Bool
    private let colors: [String: String]

    private enum CodingKeys: String, CodingKey {
        case isDark = "dark"
        case colors
    }

    var background: Color { color("background") }
    var raised: Color { color("raised") }
    var ink: Color { color("ink") }
    var subtle: Color { color("ink-subtle") }
    var muted: Color { color("ink-muted") }
    var faint: Color { color("ink-faint") }
    var fill: Color { color("fill") }
    var strongFill: Color { color("fill-active") }
    var hairline: Color { color("hairline") }
    var accent: Color { color("accent") }
    var onAccent: Color { color("on-accent") }
    var blocked: Color { color("blocked") }
    var working: Color { color("working") }

    /// The dot of a row's `mark`, or nothing for one drawn as a ring.
    func dot(_ mark: String) -> Color? {
        switch mark {
        case "blocked", "done": color(mark)
        case "error", "failed": color("failed")
        case "idle": faint
        default: nil
        }
    }

    private func color(_ name: String) -> Color {
        Color(hex: colors[name] ?? Self.zenInk.colors[name] ?? "")
    }

    /// Shown until the bridge has sent the Mac's own.
    static let zenInk = Theme(
        isDark: true,
        colors: [
            "background": "#0a0d14", "raised": "#1b1e25", "ink": "#dce3ee", "ink-subtle": "#a2a8b2",
            "ink-muted": "#797e88",
            "ink-faint": "#60656d", "fill": "#191c23", "fill-active": "#272b33", "hairline": "#1f222a",
            "accent": "#6ee6b8",
            "on-accent": "#0a0d14",
            "blocked": "#f2707a", "working": "#ebc17a", "done": "#6e9bff", "failed": "#f2707a",
        ]
    )
}

extension Color {
    init(hex: String) {
        let value = UInt32(hex.dropFirst(), radix: 16) ?? 0
        let part = { (shift: UInt32) in Double((value >> shift) & 0xff) / 255 }
        self.init(red: part(16), green: part(8), blue: part(0))
    }
}

extension EnvironmentValues {
    @Entry var theme = Theme.zenInk
}
