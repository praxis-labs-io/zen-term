import AppKit

// The view hierarchy stays at the committed layout. Only the card layers and their ordering travel.
@MainActor
final class PaneFlights {
    private var flight: Flight?
    private weak var activeTab: NSView?

    func activate(_ tab: NSView?) {
        if activeTab !== tab { cancel() }
        activeTab = tab
    }

    func isActive(_ view: NSView) -> Bool { activeTab.map(view.isDescendant(of:)) == true }

    func schedule(
        _ steps: [PaneFlightPlan.Step], in scope: NSView, views: [Int: NSView],
        pointerCanvas: NSView, pointerOverlay: NSView?, isolating: Set<Int>
    ) {
        cancel()
        guard !steps.isEmpty else { return }
        let targets = steps.compactMap { step in
            views[step.token].map { Target(view: $0, step: step, isolated: isolating.contains(step.token)) }
        }
        flight = Flight(scope: scope, targets: targets, pointerCanvas: pointerCanvas, pointerOverlay: pointerOverlay)
        for target in targets {
            var current = target.view
            while let view = current {
                view.wantsLayer = true
                if view === scope { break }
                current = view.superview
            }
            target.view?.needsDisplay = true
        }
    }

    func visibleFrame(of view: NSView, in scope: NSView) -> CGRect {
        let queuedPose = flight.flatMap { flight -> CGRect? in
            guard let previousScope = flight.scope,
                let target = flight.targets.first(where: { $0.view === view })
            else { return nil }
            return previousScope.convert(target.step.start, to: scope)
        }
        let model = view.convert(view.bounds, to: scope)
        if flight?.started == false { return queuedPose ?? model }
        guard let layer = view.layer, let presented = layer.presentation(),
            let reference = presentationReference(of: view, under: scope),
            let referenceLayer = reference.layer, let visibleReference = referenceLayer.presentation(),
            path(from: layer, to: referenceLayer).last?.superlayer === referenceLayer
        else { return queuedPose ?? model }
        let rest = layer.convert(layer.bounds, to: referenceLayer)
        let shown = presented.convert(presented.bounds, to: visibleReference)
        let origin = scopePoint(shown.center - rest.center, in: reference, layer: referenceLayer)
        let referenceFrame = view.convert(view.bounds, to: reference)
        let visible = CGRect(
            x: referenceFrame.midX + origin.x - shown.width / 2,
            y: referenceFrame.midY + origin.y - shown.height / 2, width: shown.width, height: shown.height)
        return reference.convert(visible, to: scope)
    }

    private func presentationReference(of view: NSView, under scope: NSView) -> NSView? {
        // The window's content view can be unbacked even while a float inside it is showing a presentation layer.
        var reference: NSView?
        var parent = view.superview
        while let ancestor = parent {
            if ancestor.layer?.presentation() != nil { reference = ancestor }
            if ancestor === scope { return reference }
            parent = ancestor.superview
        }
        return nil
    }

    func willDraw(_ view: NSView) {
        guard let flight, !flight.started, flight.targets.contains(where: { $0.view === view }) else { return }
        guard let scope = flight.scope, scope.window?.isVisible == true, !scope.isHiddenOrHasHiddenAncestor,
            !Motion.isReduceMotionEnabled(),
            flight.targets.allSatisfy({ $0.isValid(in: scope) })
        else { return cancel() }

        // AppKit can create the backing layers after mounting the views, on the way to their first draw.
        guard let scopeLayer = scope.layer else { return }
        let routes = flight.targets.compactMap { target -> [CALayer]? in
            guard let layer = target.view?.layer else { return nil }
            let route = path(from: layer, to: scopeLayer)
            return route.last?.superlayer === scopeLayer ? route : nil
        }
        guard routes.count == flight.targets.count else { return }

        flight.started = true
        let completion = { [weak self, weak flight] in
            if let flight, self?.flight === flight { self?.cancel() }
        }
        Motion.run(completion: completion) {
            CATransaction.setDisableActions(true)
            let stageHost = flight.pointerOverlay?.layer
            let front = stageHost?.sublayers?.map(\.zPosition).max() ?? 0
            for (target, route) in zip(flight.targets, routes) {
                guard let layer = route.first else { continue }
                let isolation =
                    target.isolated
                    ? stageHost.flatMap { PaneFlightLayerLift(layer, to: $0, z: front + (target.step.lifts ? 2 : 1)) }
                    : nil
                if let isolation { flight.isolated.append(isolation) }
                guard let parent = layer.superlayer else { continue }
                if isolation == nil { flight.allowTravel(through: route.dropFirst()) }
                let delta = scopePoint(target.step.start.center - target.step.end.center, in: scope, layer: scopeLayer)
                let restCenter = scopeLayer.convert(layer.frame.center, from: parent)
                let center = parent.convert(restCenter + delta, from: scopeLayer)
                let start = CGRect(
                    x: center.x - target.step.start.width / 2, y: center.y - target.step.start.height / 2,
                    width: target.step.start.width, height: target.step.start.height)
                Motion.PaneSlide.move(layer, from: start, lifted: target.step.lifts)
                if target.step.lifts, isolation == nil {
                    // A shown float sits above the tab and below its window's chrome.
                    for branch in route.prefix(while: { $0 !== stageHost }) {
                        Motion.PaneSlide.raise(branch)
                        flight.raised.append(branch)
                    }
                }
                flight.moving.append(layer)
            }
        }
    }

    func takePose(of view: NSView) -> CGRect? {
        guard let scope = flight?.scope, flight?.targets.contains(where: { $0.view === view }) == true else {
            return nil
        }
        let frame = visibleFrame(of: view, in: scope)
        cancel()
        return scope.convert(frame, to: nil)
    }

    func settlePointer(at pointInWindow: CGPoint) -> Bool {
        guard let flight, let scope = flight.scope else { return false }
        defer { cancel() }
        let point = scope.convert(pointInWindow, from: nil)
        var drawn: [Int: CGRect] = [:]
        var settled: [Int: CGRect] = [:]
        for target in flight.targets {
            guard let view = target.view, view.isDescendant(of: scope) else { continue }
            drawn[target.step.token] = visibleFrame(of: view, in: scope)
            settled[target.step.token] = view.convert(view.bounds, to: scope)
        }
        guard PaneFlightInput.disagrees(at: point, settled: settled, drawn: drawn),
            let content = scope.window?.contentView,
            let hit = content.hitTest(scope.convert(point, to: content.superview))
        else { return false }
        return flight.coversInput(on: hit)
    }

    func cancel(in scope: NSView) {
        guard let flight else { return }
        if flight.scope?.isDescendant(of: scope) == true
            || flight.pointerCanvas.map(scope.isDescendant(of:)) == true
        {
            cancel()
        }
    }

    func cancel(containing view: NSView) {
        if flight?.targets.contains(where: { $0.view === view }) == true { cancel() }
    }

    func cancel() {
        guard let previous = flight else { return }
        flight = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        previous.moving.forEach(Motion.PaneSlide.cancelMove)
        previous.raised.forEach(Motion.PaneSlide.cancelRaise)
        for lift in previous.isolated { lift.restore() }
        for layer in previous.unclipped { layer.masksToBounds = true }
        CATransaction.commit()
    }

    private func path(from layer: CALayer, to scope: CALayer) -> [CALayer] {
        var result: [CALayer] = []
        var current: CALayer? = layer
        while let item = current, item !== scope {
            result.append(item)
            current = item.superlayer
        }
        return result
    }

    private func scopePoint(_ point: CGPoint, in view: NSView, layer: CALayer) -> CGPoint {
        CGPoint(x: point.x, y: view.isFlipped == layer.isGeometryFlipped ? point.y : -point.y)
    }

    private struct Target {
        weak var view: NSView?
        let step: PaneFlightPlan.Step
        let isolated: Bool

        @MainActor func isValid(in scope: NSView) -> Bool {
            guard let view, view.isDescendant(of: scope), !view.isHiddenOrHasHiddenAncestor else { return false }
            return view.convert(view.bounds, to: scope) == step.end
        }
    }

    private final class Flight {
        weak var scope: NSView?
        weak var pointerCanvas: NSView?
        weak var pointerOverlay: NSView?
        let targets: [Target]
        var started = false
        var unclipped: [CALayer] = []
        var raised: [CALayer] = []
        var moving: [CALayer] = []
        var isolated: [PaneFlightLayerLift] = []

        init(scope: NSView, targets: [Target], pointerCanvas: NSView, pointerOverlay: NSView?) {
            self.scope = scope
            self.targets = targets
            self.pointerCanvas = pointerCanvas
            self.pointerOverlay = pointerOverlay
        }

        @MainActor func coversInput(on hit: NSView) -> Bool {
            [pointerCanvas, pointerOverlay].compactMap { $0 }.contains { hit === $0 || hit.isDescendant(of: $0) }
        }

        func allowTravel(through parents: some Sequence<CALayer>) {
            for layer in parents where layer.masksToBounds {
                unclipped.append(layer)
                layer.masksToBounds = false
            }
        }
    }
}

extension CGRect {
    fileprivate var center: CGPoint { CGPoint(x: midX, y: midY) }
}

private func + (lhs: CGPoint, rhs: CGPoint) -> CGPoint {
    CGPoint(x: lhs.x + rhs.x, y: lhs.y + rhs.y)
}

private func - (lhs: CGPoint, rhs: CGPoint) -> CGPoint {
    CGPoint(x: lhs.x - rhs.x, y: lhs.y - rhs.y)
}
