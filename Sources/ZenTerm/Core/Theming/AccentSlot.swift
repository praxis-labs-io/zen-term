import Foundation
import ZenTermCore

extension AccentSlot {
    // The core lists the slots in ANSI order. Read once, so painting makes no core call.
    private static let ansiIndices = Dictionary(uniqueKeysWithValues: zip(allCases, 0...))
    private static let hueFamilies = Dictionary(uniqueKeysWithValues: allCases.map { ($0, $0.family()) })
    private static let displayNames = Dictionary(
        uniqueKeysWithValues: allCases.map { ($0, $0.token().replacingOccurrences(of: "-", with: " ").capitalized) })

    var ansiIndex: Int { Self.ansiIndices[self] ?? 0 }

    var hueFamily: AccentSlot { Self.hueFamilies[self] ?? self }

    var displayName: String { Self.displayNames[self] ?? "" }

    var isBright: Bool { hueFamily != self }
}
