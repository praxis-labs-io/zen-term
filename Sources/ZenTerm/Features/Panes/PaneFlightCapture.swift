import AppKit

struct PaneFlightCapture {
    private weak var window: HostWindow?
    private let starts: [Int: CGRect]
    private let moving: Int

    init?(in scope: NSView, from views: [Int: NSView], moving: Int) {
        guard let window = scope.window as? HostWindow, window.isVisible, !window.isMiniaturized,
            window.paneFlights.isActive(scope), !scope.isHiddenOrHasHiddenAncestor, !Motion.isReduceMotionEnabled()
        else { return nil }
        let frames = views.compactMapValues { view -> CGRect? in
            guard Self.canShow(view, in: scope) else { return nil }
            return window.paneFlights.visibleFrame(of: view, in: scope)
        }
        guard frames[moving] != nil else { return nil }
        self.window = window
        self.starts = frames
        self.moving = moving
    }

    func play(in scope: NSView, to views: [Int: NSView]) {
        guard let window, scope.window === window, !scope.isHiddenOrHasHiddenAncestor,
            !Motion.isReduceMotionEnabled()
        else { return }
        let frames = views.compactMapValues { view -> CGRect? in
            guard Self.canShow(view, in: scope) else { return nil }
            return view.convert(view.bounds, to: scope)
        }
        let steps = PaneFlightPlan.steps(from: starts, to: frames, moving: moving)
        window.paneFlights.schedule(steps, in: scope, views: views)
    }

    private static func canShow(_ view: NSView, in scope: NSView) -> Bool {
        view.isDescendant(of: scope) && !view.isHiddenOrHasHiddenAncestor && !view.visibleRect.isEmpty
    }
}
