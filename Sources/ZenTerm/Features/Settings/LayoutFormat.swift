import CoreGraphics
import Foundation
import ZenTermCore

enum LayoutFormat {
    /// `%g` uses the C locale and drops trailing zeros, matching a hand-written file.
    static func number(_ value: CGFloat) -> String { String(format: "%g", Double(value)) }

    static func parseNumber(_ text: String, in range: ClosedRange<CGFloat>) -> CGFloat? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, let n = Double(trimmed) else { return nil }
        let value = CGFloat(n)
        return range.contains(value) ? value : nil
    }

    static func joinArgs(_ args: [String]) -> String { args.joined(separator: " ") }

    static func boolToken(_ on: Bool) -> String { on ? "true" : "false" }

    static func batteryStopToken(_ stop: UInt8?) -> String { stop.map(String.init) ?? "never" }

    static func hideToolbarButtonsToken(_ hidden: Set<ToolbarButton>) -> String {
        ToolbarButton.allCases.filter(hidden.contains).map { $0.token() }.joined(separator: ",")
    }
}
