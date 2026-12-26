import AppKit

// A view whose presses must reach it instead of moving the window, where it sits inside the titlebar.
@MainActor
protocol TitlebarCovered: NSView {}

extension PanelHostView: TitlebarCovered {}
extension TerminalTabChip: TitlebarCovered {}
