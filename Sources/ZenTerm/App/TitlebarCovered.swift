import AppKit

// A view whose presses must reach it instead of moving the window, where it sits inside the titlebar.
@MainActor
protocol TitlebarCovered: NSView {
    var titlebarCoveredRect: NSRect { get }
}

extension PanelHostView: TitlebarCovered {
    var titlebarCoveredRect: NSRect { bounds }
}

extension TerminalTabChip: TitlebarCovered {
    // A chip scrolled out of the bar leaves the sidebar's strip and the toolbar free to move the window.
    var titlebarCoveredRect: NSRect {
        guard let clip = enclosingScrollView?.contentView else { return bounds }
        let shown = bounds.intersection(convert(clip.bounds, from: clip))
        return shown.isNull ? .zero : shown
    }
}
