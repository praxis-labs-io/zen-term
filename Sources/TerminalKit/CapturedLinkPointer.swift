import AppKit
internal import GhosttyKit

// Finds the link a right-click is on, and finds and opens web links under ⌘ in a pane on another machine whose program
// captures the mouse. libghostty looks for links there only under Shift, so Shift is added for the look alone. libghostty
// drops that report as a repeat of the program's own, except under SGR pixel reports (mode 1016), where the program sees
// a Shift motion too.
final class CapturedLinkPointer {
    weak var owner: GhosttySurface?

    private var hovered: String?
    private var announced: String?
    private var isLooking = false
    private var lookedAt: CGPoint?
    private var click = LinkClick()

    // Nil in a pane on this Mac, which keeps libghostty's own handling.
    private var surface: ghostty_surface_t? { owner?.machine == nil ? nil : owner?.surfacePtr }

    private var cell: CGSize {
        let metrics = owner?.cellMetrics
        return CGSize(width: metrics?.cellWidth ?? 0, height: metrics?.cellHeight ?? 0)
    }

    private static let command = GHOSTTY_MODS_SUPER
    private static let commandShift = ghostty_input_mods_e(GHOSTTY_MODS_SUPER.rawValue | GHOSTTY_MODS_SHIFT.rawValue)

    static func isCommandAlone(_ mods: ghostty_input_mods_e) -> Bool {
        let held = [GHOSTTY_MODS_SHIFT, GHOSTTY_MODS_CTRL, GHOSTTY_MODS_ALT, GHOSTTY_MODS_SUPER]
            .reduce(0) { $0 | $1.rawValue }
        return mods.rawValue & held == GHOSTTY_MODS_SUPER.rawValue
    }

    func hoverChanged(to link: String?) {
        hovered = link
        if !isLooking { announce() }
    }

    // True when libghostty already has the position, or must not: the program saw no press for a drag to follow.
    func move(to point: CGPoint, mods: ghostty_input_mods_e, buttonsDown: Int) -> Bool {
        guard let surface else { return false }
        if click.isPressed { click.drag(to: point, cell: cell) }
        if click.isPressed { return true }
        guard buttonsDown == 0, point.x >= 0, Self.looks(surface, mods) else {
            stopLooking(mods)
            return false
        }
        _ = webLink(surface, at: point)
        return true
    }

    // True when the press is on a web link, which the program is then never told about.
    func press(_ event: NSEvent, at point: CGPoint, buttonsDown: Int) -> Bool {
        guard let surface else { return false }
        click.reset()
        guard buttonsDown & ~1 == 0, Self.looks(surface, event.ghosttyMods), let link = webLink(surface, at: point)
        else {
            stopLooking(event.ghosttyMods)
            return false
        }
        click.press(link, at: point, clickCount: event.clickCount)
        return true
    }

    func cancelClick() { click.cancel() }

    // AppKit sends a plain move only with no button down, so a press still held here lost its release.
    func forgetClick() { click.reset() }

    // True when the press was withheld, so the program is not told of the release either.
    func release(_ event: NSEvent, at point: CGPoint, overPane: Bool) -> Bool {
        guard let surface else { return false }
        let release = click.release {
            overPane && Self.looks(surface, event.ghosttyMods) ? webLink(surface, at: point) : nil
        }
        if case .opens = release { open(surface) }
        if release != .notOurs { stopLooking(event.ghosttyMods) }
        return release != .notOurs
    }

    func stopLooking(_ mods: ghostty_input_mods_e) {
        guard let surface, let point = lookedAt else { return }
        lookedAt = nil
        retire(surface)
        ghostty_surface_mouse_pos(surface, point.x, point.y, mods)
    }

    // The program's own report, without Shift, goes first so that the Shift one is the repeat.
    private func webLink(_ surface: ghostty_surface_t, at point: CGPoint) -> String? {
        isLooking = true
        retire(surface)
        ghostty_surface_mouse_pos(surface, point.x, point.y, Self.command)
        retire(surface)
        hovered = nil
        ghostty_surface_mouse_pos(surface, point.x, point.y, Self.commandShift)
        lookedAt = point
        let link = hovered.flatMap { WebLink.url($0) == nil ? nil : $0 }
        if link == nil { stopLooking(Self.command) }
        isLooking = false
        hovered = link
        if link != nil || announced != nil { announce() }
        return link
    }

    // The link ⌘ would find at `point`, in a pane on any machine. Nothing is announced for the look, and the pointer goes
    // back to where the press left it.
    func link(at point: CGPoint, restoring mods: ghostty_input_mods_e) -> TerminalLink? {
        guard let owner, let surface = owner.surfacePtr, point.x >= 0, point.y >= 0 else { return nil }
        let look = ghostty_surface_mouse_captured(surface) ? Self.commandShift : Self.command
        isLooking = true
        hovered = nil
        ghostty_surface_mouse_pos(surface, -1, -1, look)
        ghostty_surface_mouse_pos(surface, point.x, point.y, look)
        let found = hovered
        ghostty_surface_mouse_pos(surface, -1, -1, look)
        ghostty_surface_mouse_pos(surface, point.x, point.y, mods)
        isLooking = false
        if hovered != announced { announce() }
        return found.map { text in
            TerminalLink(
                text, isShown: isShown(text, at: point), machine: owner.machine, folder: owner.currentDirectory)
        }
    }

    private func isShown(_ link: String, at point: CGPoint) -> Bool {
        guard let grid = owner?.grid, let metrics = owner?.cellMetrics else { return false }
        let cell = TerminalGridPoint(
            row: grid.viewportTop + max(Int((point.y - metrics.gridInset) / metrics.cellHeight), 0),
            column: min(max(Int((point.x - metrics.gridInset) / metrics.cellWidth), 0), metrics.columns - 1))
        return ShownLink.covers(link, at: cell, row: grid.row)
    }

    // libghostty ignores a position it already holds, and looks for a link again only once the pointer has left its cell.
    private func retire(_ surface: ghostty_surface_t) {
        ghostty_surface_mouse_pos(surface, -1, -1, Self.command)
    }

    // A selection left by a Shift-drag would turn this press into an extension of it, so it goes first, as any click
    // on a program that captures the mouse clears it. The second clear drops what a repeated click selects.
    private func open(_ surface: ghostty_surface_t) {
        ghostty_surface_clear_selection(surface)
        GhosttyInput.mouseButton(surface, GHOSTTY_MOUSE_PRESS, GHOSTTY_MOUSE_LEFT, Self.commandShift)
        ghostty_surface_clear_selection(surface)
        GhosttyInput.mouseButton(surface, GHOSTTY_MOUSE_RELEASE, GHOSTTY_MOUSE_LEFT, Self.commandShift)
    }

    private func announce() {
        announced = hovered
        guard let owner else { return }
        owner.delegate?.surface(owner, hoveredLinkDidChange: hovered)
    }

    private static func looks(_ surface: ghostty_surface_t, _ mods: ghostty_input_mods_e) -> Bool {
        isCommandAlone(mods) && ghostty_surface_mouse_captured(surface)
    }
}
