import AppKit
import TerminalKit

// Files dropped on a terminal pane, which paste into it as copied files do.
@MainActor
final class FileDrop {
    private weak var window: WindowController?

    init(window: WindowController) { self.window = window }

    func operation(for drag: NSDraggingInfo) -> NSDragOperation {
        surface(at: drag.draggingLocation) == nil ? [] : .copy
    }

    // A pane that already has the keyboard is not asked for again, since taking focus ends scroll mode.
    func perform(_ drag: NSDraggingInfo) -> Bool {
        let files = TerminalPaste.files(on: drag.draggingPasteboard)
        guard !files.isEmpty, let window, let clipboardPaste = window.clipboardPaste,
            let surface = surface(at: drag.draggingLocation)
        else { return false }
        if window.window.firstResponder !== surface.view { surface.delegate?.surfaceWantsFocus(surface) }
        clipboardPaste.paste(files, into: surface) { [weak window] in window?.showToast($0) }
        return true
    }

    // The hit test answers for whatever covers a pane, so a drop on a float never lands in the pane under it.
    private func surface(at point: NSPoint) -> TerminalSurface? {
        guard let window, !window.isModalOverlayOpen, !window.isConfirmOpen,
            let hit = window.window.contentView?.hitTest(point),
            let card = sequence(first: hit, next: \.superview).first(where: { $0 is PanelHostView || $0 is CardView })
        else { return nil }
        return window.allTerminalSurfaces.first { $0.view.isDescendant(of: card) }
    }
}
