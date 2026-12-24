import AppKit

struct PaneFlightCapture {
    private weak var window: HostWindow?
    private weak var tab: NSView?
    private weak var measurementScope: NSView?
    private let starts: [Int: CGRect]
    private let moving: Int
    private let fallback: Int?

    init?(
        in scope: NSView, tab: NSView? = nil, from views: [Int: NSView], moving: Int, fallback: Int? = nil
    ) {
        let active = tab ?? scope
        guard let window = scope.window as? HostWindow, window.isVisible, !window.isMiniaturized,
            window.paneFlights.isActive(active), window.hoverCover == nil, window.attachedSheet == nil,
            !active.isHiddenOrHasHiddenAncestor, !Motion.isReduceMotionEnabled()
        else { return nil }
        let frames = views.compactMapValues { view -> CGRect? in
            guard Self.canShow(view, in: scope) else { return nil }
            return window.paneFlights.visibleFrame(of: view, in: scope)
        }
        guard frames[moving] != nil || fallback.flatMap({ frames[$0] }) != nil else { return nil }
        self.window = window
        self.tab = active
        self.measurementScope = scope
        self.starts = frames
        self.moving = moving
        self.fallback = fallback
    }

    func play(
        in scope: NSView, to views: [Int: NSView], pointerOverlay: NSView? = nil, isolating: Set<Int> = []
    ) {
        guard let window, let tab, let measurementScope, scope.window === window, window.paneFlights.isActive(tab),
            window.hoverCover == nil, window.attachedSheet == nil,
            !tab.isHiddenOrHasHiddenAncestor, !Motion.isReduceMotionEnabled()
        else { return }
        let frames = views.compactMapValues { view -> CGRect? in
            guard Self.canShow(view, in: scope) else { return nil }
            return view.convert(view.bounds, to: scope)
        }
        let startFrames =
            measurementScope === scope ? starts : starts.mapValues { measurementScope.convert($0, to: scope) }
        let steps = PaneFlightPlan.steps(from: startFrames, to: frames, moving: moving, fallback: fallback)
        window.paneFlights.schedule(
            steps, in: scope, views: views, pointerCanvas: tab, pointerOverlay: pointerOverlay, isolating: isolating)
    }

    private static func canShow(_ view: NSView, in scope: NSView) -> Bool {
        view.isDescendant(of: scope) && !view.isHiddenOrHasHiddenAncestor && !view.visibleRect.isEmpty
    }
}
