import AppKit

enum Motion {
    enum Spring {
        static let mass: CGFloat = 1
        static let stiffness: CGFloat = 1400
        static let damping: CGFloat = 48

        static func make(keyPath: String) -> CASpringAnimation {
            let spring = CASpringAnimation(keyPath: keyPath)
            spring.mass = mass
            spring.stiffness = stiffness
            spring.damping = damping
            spring.initialVelocity = 0
            spring.duration = spring.settlingDuration
            return spring
        }
    }

    static let pageSlideDuration: CFTimeInterval = 0.28
    static let landingTiming = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
    static let easeOutTiming = CAMediaTimingFunction(name: .easeOut)
    static let loopDuration: CFTimeInterval = 0.9
    static let fadeDuration: CFTimeInterval = 0.18
    static let entranceFadeDuration: CFTimeInterval = 0.11
    static let hoverIntent: TimeInterval = 0.45
    static let entranceScale: CGFloat = 0.97
    static let zoomScale: CGFloat = 0.9

    enum Linger {
        static let ack: TimeInterval = 0.7
        static let readout: TimeInterval = 1.2
        static let notice: TimeInterval = 2.5
        static let toast: TimeInterval = 4
    }

    static var isReduceMotionEnabled: () -> Bool = {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    // Every completion that waits on Core Animation passes through here, so a test can hold it and land it.
    static var landing: (@escaping () -> Void) -> () -> Void = { $0 }

    static func springScaleFade(_ view: NSView, appearing: Bool, completion: (() -> Void)? = nil) {
        view.wantsLayer = true
        view.layoutSubtreeIfNeeded()
        guard let layer = view.layer else {
            completion?()
            return
        }

        let shownTransform = CATransform3DIdentity
        let hiddenTransform = centeredScale(entranceScale, in: layer.bounds)
        let targetTransform = appearing ? shownTransform : hiddenTransform
        let targetOpacity: Float = appearing ? 1 : 0

        if isReduceMotionEnabled() {
            layer.transform = targetTransform
            layer.opacity = targetOpacity
            completion?()
            return
        }

        let interrupting = layer.animation(forKey: key("transform")) != nil
        let fromTransform: CATransform3D
        let fromOpacity: Float
        if interrupting, let p = layer.presentation() {
            fromTransform = p.transform
            fromOpacity = p.opacity
        } else {
            fromTransform = appearing ? hiddenTransform : shownTransform
            fromOpacity = appearing ? 0 : 1
        }
        layer.transform = targetTransform
        layer.opacity = targetOpacity

        let spring = Spring.make(keyPath: "transform")
        spring.fromValue = NSValue(caTransform3D: fromTransform)
        spring.toValue = NSValue(caTransform3D: targetTransform)

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = fromOpacity
        fade.toValue = targetOpacity
        fade.duration = entranceFadeDuration
        fade.timingFunction = easeOutTiming

        run(completion: completion) {
            layer.add(spring, forKey: key("transform"))
            layer.add(fade, forKey: key("opacity"))
        }
    }

    static func zoomPop(_ view: NSView, growing: Bool) {
        view.wantsLayer = true
        view.layoutSubtreeIfNeeded()
        guard let layer = view.layer else { return }
        layer.transform = CATransform3DIdentity
        layer.opacity = 1
        if isReduceMotionEnabled() { return }

        let fromScale = growing ? zoomScale : 2 - zoomScale
        let scale = CABasicAnimation(keyPath: "transform")
        scale.fromValue = NSValue(caTransform3D: centeredScale(fromScale, in: layer.bounds))
        scale.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        scale.duration = pageSlideDuration
        scale.timingFunction = landingTiming

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = entranceFadeDuration
        fade.timingFunction = easeOutTiming

        run(completion: nil) {
            layer.add(scale, forKey: "zoom.transform")
            layer.add(fade, forKey: "zoom.opacity")
        }
    }

    static func slideSwap(
        incoming: NSView, outgoing: NSView?, offset: CGVector,
        duration: CFTimeInterval = pageSlideDuration, completion: @escaping () -> Void
    ) {
        incoming.wantsLayer = true
        outgoing?.wantsLayer = true
        guard let inLayer = incoming.layer else {
            completion()
            return
        }
        if isReduceMotionEnabled() {
            inLayer.transform = CATransform3DIdentity
            completion()
            return
        }
        inLayer.transform = CATransform3DIdentity
        let slideIn = CABasicAnimation(keyPath: "transform.translation")
        slideIn.fromValue = NSValue(size: NSSize(width: offset.dx, height: offset.dy))
        slideIn.toValue = NSValue(size: .zero)
        slideIn.duration = duration
        slideIn.timingFunction = landingTiming

        let outLayer = outgoing?.layer
        outLayer?.transform = CATransform3DMakeTranslation(-offset.dx, -offset.dy, 0)
        let slideOut = CABasicAnimation(keyPath: "transform.translation")
        slideOut.fromValue = NSValue(size: .zero)
        slideOut.toValue = NSValue(size: NSSize(width: -offset.dx, height: -offset.dy))
        slideOut.duration = duration
        slideOut.timingFunction = landingTiming

        run(completion: completion) {
            inLayer.add(slideIn, forKey: key("transform.translation"))
            outLayer?.add(slideOut, forKey: key("transform.translation"))
        }
    }

    // Under Reduce Motion the incoming view still fades in, shorter, over an outgoing one that holds still.
    static func handOff(outgoing: NSView?, incoming: NSView, completion: @escaping () -> Void) {
        typealias Timing = MachineConnect
        incoming.wantsLayer = true
        outgoing?.wantsLayer = true
        guard let inLayer = incoming.layer else { return completion() }
        let reduced = isReduceMotionEnabled()
        inLayer.opacity = 1
        let fadeIn = CABasicAnimation(keyPath: "opacity")
        fadeIn.fromValue = 0
        fadeIn.toValue = 1
        fadeIn.duration = reduced ? Timing.reducedTerminalFade : Timing.terminalFadeIn
        fadeIn.timingFunction = easeOutTiming
        let pop = Spring.make(keyPath: "transform")
        pop.fromValue = NSValue(caTransform3D: centeredScale(entranceScale, in: inLayer.bounds))
        pop.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        if !reduced {
            inLayer.transform = CATransform3DIdentity
            for entering in [fadeIn, pop] {
                entering.beginTime = inLayer.convertTime(CACurrentMediaTime(), from: nil) + Timing.terminalDelay
                entering.fillMode = .backwards
            }
        }
        let outLayer = reduced ? nil : outgoing?.layer
        let shrunk = outLayer.map { centeredScale(Timing.handOffScale, in: $0.bounds) }
        outLayer?.opacity = 0
        if let shrunk { outLayer?.transform = shrunk }
        let fadeOut = CABasicAnimation(keyPath: "opacity")
        fadeOut.fromValue = 1
        fadeOut.toValue = 0
        let shrink = CABasicAnimation(keyPath: "transform")
        shrink.fromValue = NSValue(caTransform3D: CATransform3DIdentity)
        shrink.toValue = shrunk.map { NSValue(caTransform3D: $0) }
        for leaving in [fadeOut, shrink] {
            leaving.duration = Timing.handOffFadeOut
            leaving.timingFunction = easeOutTiming
        }

        run(completion: completion) {
            inLayer.add(fadeIn, forKey: key("opacity"))
            if !reduced { inLayer.add(pop, forKey: key("transform")) }
            outLayer?.add(fadeOut, forKey: key("opacity"))
            outLayer?.add(shrink, forKey: key("transform"))
        }
    }

    static func drawerSlide(
        panel: NSView, opening: Bool, parkOffset: CGVector,
        animate: [(constraint: NSLayoutConstraint, to: CGFloat)], in root: NSView,
        beforeSlide: () -> Void, completion: @escaping () -> Void
    ) {
        let slideStarts = animate.map(\.constraint.constant)
        for (constraint, target) in animate { constraint.constant = target }
        root.layoutSubtreeIfNeeded()
        beforeSlide()
        for (pair, start) in zip(animate, slideStarts) { pair.constraint.constant = start }
        root.layoutSubtreeIfNeeded()

        let parked = CATransform3DMakeTranslation(parkOffset.dx, parkOffset.dy, 0)
        let restT = opening ? CATransform3DIdentity : parked
        panel.wantsLayer = true
        panel.layer?.transform = restT
        let slideAnim = CABasicAnimation(keyPath: "transform")
        slideAnim.fromValue = NSValue(caTransform3D: opening ? parked : CATransform3DIdentity)
        slideAnim.toValue = NSValue(caTransform3D: restT)
        slideAnim.duration = pageSlideDuration
        slideAnim.timingFunction = landingTiming

        NSAnimationContext.runAnimationGroup(
            { ctx in
                ctx.duration = pageSlideDuration
                ctx.timingFunction = landingTiming
                for (constraint, target) in animate { constraint.animator().constant = target }
                panel.layer?.add(slideAnim, forKey: "drawer.slide")
            }, completionHandler: landing(completion))
    }

    // Reduce Motion asks for a fade in place of movement, so this one keeps fading where the others snap.
    // A reveal can be reversed inside its own duration, so a run already in flight is picked up where it is.
    static func slideFade(
        _ view: NSView, appearing: Bool, from offset: CGVector,
        duration: CFTimeInterval = pageSlideDuration, completion: (() -> Void)? = nil
    ) {
        view.wantsLayer = true
        guard let layer = view.layer else {
            completion?()
            return
        }
        let targetOpacity: Float = appearing ? 1 : 0
        let parked = NSSize(width: offset.dx, height: offset.dy)
        let interrupted = layer.animation(forKey: key("opacity")) != nil ? layer.presentation() : nil
        layer.transform = CATransform3DIdentity
        layer.opacity = targetOpacity

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = interrupted?.opacity ?? (appearing ? 0 : 1)
        fade.toValue = targetOpacity
        fade.duration = duration
        fade.timingFunction = easeOutTiming

        guard !isReduceMotionEnabled() else {
            run(completion: completion) { layer.add(fade, forKey: key("opacity")) }
            return
        }

        let held = interrupted.map { NSSize(width: $0.transform.m41, height: $0.transform.m42) }
        let slide = CABasicAnimation(keyPath: "transform.translation")
        slide.fromValue = NSValue(size: held ?? (appearing ? parked : .zero))
        slide.toValue = NSValue(size: appearing ? .zero : parked)
        slide.duration = duration
        slide.timingFunction = landingTiming

        run(completion: completion) {
            layer.add(slide, forKey: key("transform.translation"))
            layer.add(fade, forKey: key("opacity"))
        }
    }

    static func fade(
        _ view: NSView, to opacity: Float,
        duration: CFTimeInterval = fadeDuration, completion: (() -> Void)? = nil
    ) {
        view.wantsLayer = true
        guard let layer = view.layer else {
            completion?()
            return
        }
        if isReduceMotionEnabled() {
            layer.opacity = opacity
            completion?()
            return
        }
        let interrupted = layer.animation(forKey: key("opacity")) != nil ? layer.presentation() : nil
        let from = interrupted?.opacity ?? layer.opacity
        layer.opacity = opacity
        let anim = CABasicAnimation(keyPath: "opacity")
        anim.fromValue = from
        anim.toValue = opacity
        anim.duration = duration
        anim.timingFunction = easeOutTiming
        run(completion: completion) {
            layer.add(anim, forKey: key("opacity"))
        }
    }

    // Dissolves the layer's next change of content, so a swapped image and fill fade rather than cut.
    // A dissolve that stands in for movement asks to run under Reduce Motion too.
    static func crossfade(_ layer: CALayer, duration: CFTimeInterval = fadeDuration, whenReduced: Bool = false) {
        guard whenReduced || !isReduceMotionEnabled() else { return }
        let dissolve = CATransition()
        dissolve.type = .fade
        dissolve.duration = duration
        layer.add(dissolve, forKey: "motion.crossfade")
    }

    /// Animated explicitly, and written with implicit actions off so a standalone sublayer snaps under Reduce Motion.
    static func ease(
        _ layer: CALayer,
        keyPath: String,
        to value: Any?,
        from start: Any? = nil,
        duration: CFTimeInterval = fadeDuration,
        completion: (() -> Void)? = nil
    ) {
        let from = start ?? layer.presentation()?.value(forKeyPath: keyPath) ?? layer.value(forKeyPath: keyPath)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.setValue(value, forKeyPath: keyPath)
        CATransaction.commit()

        if isReduceMotionEnabled() {
            completion?()
            return
        }

        let anim = CABasicAnimation(keyPath: keyPath)
        anim.fromValue = from
        anim.toValue = value
        anim.duration = duration
        anim.timingFunction = easeOutTiming

        run(completion: completion) {
            layer.add(anim, forKey: key(keyPath))
        }
    }

    // The keyframes drive position.x as the leading edge, so the layer's anchorPoint must be (0, 0.5).
    static func stretch(_ layer: CALayer, to target: CGRect, animated: Bool) {
        guard animated || layer.frame != target else { return }
        let start = layer.presentation()?.frame ?? layer.frame
        layer.removeAnimation(forKey: "stretch.left")
        layer.removeAnimation(forKey: "stretch.width")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.frame = target
        CATransaction.commit()
        guard animated, !isReduceMotionEnabled() else { return }

        let movingRight = target.midX >= start.midX
        let leftValues: [CGFloat] =
            movingRight
            ? [start.minX, start.minX, target.minX] : [start.minX, target.minX, target.minX]
        let widthValues: [CGFloat] =
            movingRight
            ? [start.width, target.maxX - start.minX, target.width]
            : [start.width, start.maxX - target.minX, target.width]

        let left = CAKeyframeAnimation(keyPath: "position.x")
        left.values = leftValues.map { $0 as NSNumber }
        let width = CAKeyframeAnimation(keyPath: "bounds.size.width")
        width.values = widthValues.map { $0 as NSNumber }
        for anim in [left, width] {
            anim.keyTimes = [0, 0.5, 1]
            anim.duration = pageSlideDuration
            anim.timingFunctions = [easeOutTiming, landingTiming]
        }
        layer.add(left, forKey: "stretch.left")
        layer.add(width, forKey: "stretch.width")
    }

    // AppKit resets a view's backing-layer transform on its next layout, so the pose lives in the animation only.
    static func morph(_ layer: CALayer, from start: CATransform3D, to end: CATransform3D) {
        guard !isReduceMotionEnabled() else { return }
        let interrupted = layer.animation(forKey: "motion.morph") != nil ? layer.presentation() : nil
        let anim = CABasicAnimation(keyPath: "transform")
        anim.fromValue = NSValue(caTransform3D: interrupted?.transform ?? start)
        anim.toValue = NSValue(caTransform3D: end)
        anim.duration = pageSlideDuration
        anim.timingFunction = landingTiming
        layer.add(anim, forKey: "motion.morph")
    }

    struct FillStop {
        let frame: CGRect
        let color: CGColor
    }

    @discardableResult
    static func slideFill(
        _ layer: CALayer, from start: FillStop, to target: FillStop, completion: (() -> Void)? = nil
    ) -> Bool {
        layer.removeAnimation(forKey: "slideFill.position")
        layer.removeAnimation(forKey: "slideFill.size")
        layer.removeAnimation(forKey: "slideFill.color")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.frame = target.frame
        layer.backgroundColor = target.color
        CATransaction.commit()
        guard !isReduceMotionEnabled() else { return false }

        func anchored(_ frame: CGRect) -> CGPoint {
            CGPoint(
                x: frame.minX + layer.anchorPoint.x * frame.width, y: frame.minY + layer.anchorPoint.y * frame.height)
        }
        let position = CABasicAnimation(keyPath: "position")
        position.fromValue = NSValue(point: anchored(start.frame))
        position.toValue = NSValue(point: anchored(target.frame))
        let size = CABasicAnimation(keyPath: "bounds.size")
        size.fromValue = NSValue(size: start.frame.size)
        size.toValue = NSValue(size: target.frame.size)
        let color = CABasicAnimation(keyPath: "backgroundColor")
        color.fromValue = start.color
        color.toValue = target.color
        for anim in [position, size, color] {
            anim.duration = pageSlideDuration
            anim.timingFunction = landingTiming
        }
        run(completion: completion) {
            layer.add(position, forKey: "slideFill.position")
            layer.add(size, forKey: "slideFill.size")
            layer.add(color, forKey: "slideFill.color")
        }
        return true
    }

    static func fold(
        _ height: NSLayoutConstraint, to target: CGFloat, turning chevron: NSView, folded: Bool, animated: Bool,
        completion: @escaping () -> Void
    ) {
        chevron.wantsLayer = true
        guard let layer = chevron.layer else { return completion() }
        let turn = foldTurn(folded, in: layer.bounds)
        let from = layer.presentation()?.transform ?? layer.transform
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = turn
        CATransaction.commit()
        guard animated, !isReduceMotionEnabled() else {
            layer.removeAnimation(forKey: key("transform"))
            height.animations = [:]
            height.constant = target
            return completion()
        }
        let spin = Spring.make(keyPath: "transform")
        spin.fromValue = NSValue(caTransform3D: from)
        spin.toValue = NSValue(caTransform3D: turn)
        layer.add(spin, forKey: key("transform"))
        let grow = Spring.make(keyPath: "constant")
        height.animations = ["constant": grow]
        NSAnimationContext.runAnimationGroup(
            { context in
                context.duration = grow.duration
                height.animator().constant = target
            }, completionHandler: landing(completion))
    }

    // A quarter turn about the chevron's center, so a view laid out after its fold sets it again.
    static func foldTurn(_ folded: Bool, in bounds: CGRect) -> CATransform3D {
        var turn = CATransform3DMakeTranslation(bounds.midX, bounds.midY, 0)
        turn = CATransform3DRotate(turn, folded ? .pi / 2 : 0, 0, 0, 1)
        return CATransform3DTranslate(turn, -bounds.midX, -bounds.midY, 0)
    }

    /// Independent of `anchorPoint`, which AppKit may put at the center or a corner.
    static func centeredScale(_ scale: CGFloat, in bounds: CGRect) -> CATransform3D {
        let cx = bounds.midX
        let cy = bounds.midY
        var t = CATransform3DMakeTranslation(cx, cy, 0)
        t = CATransform3DScale(t, scale, scale, 1)
        return CATransform3DTranslate(t, -cx, -cy, 0)
    }

    static func loop(_ layer: CALayer, keyPath: String, from start: CGFloat, to end: CGFloat) {
        guard !isReduceMotionEnabled(), !isRunning(on: layer, keyPath: keyPath) else { return }
        let sweep = CABasicAnimation(keyPath: keyPath)
        sweep.fromValue = start
        sweep.toValue = end
        sweep.duration = loopDuration
        sweep.autoreverses = true
        sweep.repeatCount = .infinity
        sweep.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(sweep, forKey: key(keyPath))
    }

    static func cancel(_ layer: CALayer, keyPath: String) {
        layer.removeAnimation(forKey: key(keyPath))
    }

    static func isRunning(on layer: CALayer, keyPath: String) -> Bool {
        layer.animation(forKey: key(keyPath)) != nil
    }

    private static func key(_ keyPath: String) -> String { "motion.\(keyPath)" }

    private static func run(completion: (() -> Void)?, _ add: () -> Void) {
        CATransaction.begin()
        CATransaction.setCompletionBlock(completion.map(landing))
        add()
        CATransaction.commit()
    }
}
