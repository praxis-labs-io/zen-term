import Foundation
import TerminalKit
import ZenTermCore

extension AccentSlot {
    // The core lists the slots in ANSI order. Read once, so painting makes no core call.
    private static let ansiIndices = Dictionary(uniqueKeysWithValues: zip(allCases, 0...))
    private static let displayNames = Dictionary(
        uniqueKeysWithValues: allCases.map { ($0, $0.token().replacingOccurrences(of: "-", with: " ").capitalized) })

    var ansiIndex: Int { Self.ansiIndices[self] ?? 0 }

    static let themeDefault: AccentSlot = .blue

    var displayName: String { Self.displayNames[self] ?? "" }

    var isBright: Bool { ansiIndex >= 8 }

    var family: AccentSlot {
        Self.allCases.first { $0.ansiIndex == ansiIndex % 8 } ?? self
    }

    func color(in terminal: TerminalTheme) -> TerminalColor {
        terminal.ansi.indices.contains(ansiIndex) ? terminal.ansi[ansiIndex] : terminal.foreground
    }
}
