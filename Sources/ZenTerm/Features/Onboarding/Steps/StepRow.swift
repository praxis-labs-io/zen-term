import AppKit

// A row on a step's card, boxed at rest.
final class StepRow: ListRow {
    override var restingFill: NSColor {
        let fill = super.restingFill
        return fill.alphaComponent > 0 ? fill : Theme.current.chrome.fill(alpha: ChromeTheme.settingsGroup)
    }
}
