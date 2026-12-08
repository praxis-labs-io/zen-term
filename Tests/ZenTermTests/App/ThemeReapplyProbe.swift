import AppKit

@testable import ZenTerm

final class ThemeReapplyProbe: NSView, ThemeReapplying {
    var reapplied = 0
    func reapplyTheme() { reapplied += 1 }
}
