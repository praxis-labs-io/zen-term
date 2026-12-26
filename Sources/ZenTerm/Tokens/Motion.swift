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

    enum Style { case current, optimized }

    static var style: Style = .optimized
    static func paced(_ current: CFTimeInterval, _ optimized: CFTimeInterval) -> CFTimeInterval {
        style == .current ? current : optimized
    }

    static var pageSlideDuration: CFTimeInterval { paced(0.28, 0.2) }
    static var drawerCloseDuration: CFTimeInterval { paced(0.28, leaveDuration) }
    static let leaveDuration: CFTimeInterval = 0.18
    static let landingTiming = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
    static let easeOutTiming = CAMediaTimingFunction(name: .easeOut)
    static let loopDuration: CFTimeInterval = 0.9
    static var fadeDuration: CFTimeInterval { paced(0.18, 0.12) }
    static var entranceFadeDuration: CFTimeInterval { paced(0.11, 0.12) }
    static let hoverIntent: TimeInterval = 0.45
    static let hoverWarmth: TimeInterval = 0.3
    static let settingsNavSettle: TimeInterval = 0.1
    static let dragHold: TimeInterval = 1
    static let entranceScale: CGFloat = 0.97
    static let zoomScale: CGFloat = 0.9

    enum Linger {
        static let ack: TimeInterval = 0.7
        static let readout: TimeInterval = 1.2
        static let notice: TimeInterval = 2.5
        static let toast: TimeInterval = 4
    }

    @MainActor final class Settings {
        var isReduced: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
        var landing: (@escaping () -> Void) -> () -> Void = { $0 }
    }

    private static let processSettings = Settings()

    #if DEBUG
        @TaskLocal static var scopedSettings: Settings?
    #endif

    private static var settings: Settings {
        #if DEBUG
            if let scopedSettings { return scopedSettings }
        #endif
        return processSettings
    }

    static var isReduceMotionEnabled: () -> Bool {
        get { settings.isReduced }
        set { settings.isReduced = newValue }
    }

    // Every completion that waits on Core Animation passes through here, so a test can hold it and land it.
    static var landing: (@escaping () -> Void) -> () -> Void {
        get { settings.landing }
        set { settings.landing = newValue }
    }

    static func springScaleFade(
        _ view: NSView, appearing: Bool, from origin: CGPoint? = nil,
        resuming: (transform: CATransform3D, opacity: Float)? = nil,
        completion: (() -> Void)? = nil
    ) {
        view.wantsLayer = true
        view.layoutSubtreeIfNeeded()
        guard let layer = view.layer else {
            completion?()
            return
        }

        let shownTransform = CATransform3DIdentity
        let pivot = style == .optimized ? origin : nil
        let hiddenTransform =
            pivot.map { scale(entranceScale, about: $0) } ?? centeredScale(entranceScale, in: layer.bounds)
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
        if let resuming {
            fromTransform = resuming.transform
            fromOpacity = resuming.opacity
        } else if interrupting, let p = layer.presentation() {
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
        if isReduceMotionEnabled() || style == .optimized { return }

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
        incoming: NSView, outgoing: NSView?, offset: CGVector, resuming: NSSize? = nil,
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
        let outLayer = outgoing?.layer
        let shown = resuming ?? outLayer.map { shownTranslation(of: $0) } ?? .zero
        let slideIn = CABasicAnimation(keyPath: "transform.translation")
        slideIn.fromValue = NSValue(size: NSSize(width: offset.dx + shown.width, height: offset.dy + shown.height))
        slideIn.toValue = NSValue(size: .zero)
        slideIn.duration = duration
        slideIn.timingFunction = landingTiming

        outLayer?.transform = CATransform3DMakeTranslation(-offset.dx, -offset.dy, 0)
        let slideOut = CABasicAnimation(keyPath: "transform.translation")
        slideOut.fromValue = NSValue(size: shown)
        slideOut.toValue = NSValue(size: NSSize(width: -offset.dx, height: -offset.dy))
        slideOut.duration = duration
        slideOut.timingFunction = landingTiming

        run(completion: completion) {
            inLayer.add(slideIn, forKey: key("transform.translation"))
            outLayer?.add(slideOut, forKey: key("transform.translation"))
        }
    }

    // The incoming canvas starts edge to edge with the outgoing one wherever a slide in flight has it drawn.
    static func shownTranslation(of layer: CALayer) -> NSSize {
        guard isRunning(on: layer, keyPath: "transform.translation"), let shown = layer.presentation()?.transform
        else { return .zero }
        return NSSize(width: shown.m41, height: shown.m42)
    }

    private static let drawerSlideKeyPath = "drawerSlide"

    static func isSlidingDrawer(_ panel: NSView) -> Bool {
        panel.layer.map { isRunning(on: $0, keyPath: drawerSlideKeyPath) } == true
    }

    static func drawerSlide(
        panel: NSView, opening: Bool, parkOffset: CGVector,
        animate: [(constraint: NSLayoutConstraint, to: CGFloat)], in root: NSView,
        duration: CFTimeInterval = pageSlideDuration, beforeSlide: () -> Void, completion: @escaping () -> Void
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
        let interrupted = isSlidingDrawer(panel) ? panel.layer?.presentation()?.transform : nil
        panel.layer?.transform = restT
        let slideAnim = CABasicAnimation(keyPath: "transform")
        slideAnim.fromValue = NSValue(
            caTransform3D: interrupted ?? (opening ? parked : CATransform3DIdentity))
        slideAnim.toValue = NSValue(caTransform3D: restT)
        slideAnim.duration = duration
        slideAnim.timingFunction = landingTiming

        NSAnimationContext.runAnimationGroup(
            { ctx in
                ctx.duration = duration
                ctx.timingFunction = landingTiming
                for (constraint, target) in animate { constraint.animator().constant = target }
                panel.layer?.add(slideAnim, forKey: key(drawerSlideKeyPath))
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
        if style == .optimized { return stretchWithCanvas(layer, from: start, to: target, movingRight: movingRight) }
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

    // The leading edge keeps pace with the canvas slide, and the trailing edge follows a beat behind.
    private static func stretchWithCanvas(_ layer: CALayer, from start: CGRect, to target: CGRect, movingRight: Bool) {
        let samples = 24
        let edges = (0...samples).map { sample -> (left: CGFloat, right: CGFloat) in
            let time = CGFloat(sample) / CGFloat(samples)
            let lead = FramePath.landing(time)
            let trail = FramePath.landing(max(0, (time - stretchLag) / (1 - stretchLag)))
            return (
                FramePath.lerp(start.minX, target.minX, movingRight ? trail : lead),
                FramePath.lerp(start.maxX, target.maxX, movingRight ? lead : trail)
            )
        }
        let left = CAKeyframeAnimation(keyPath: "position.x")
        left.values = edges.map { $0.left as NSNumber }
        let width = CAKeyframeAnimation(keyPath: "bounds.size.width")
        width.values = edges.map { ($0.right - $0.left) as NSNumber }
        for anim in [left, width] { anim.duration = pageSlideDuration }
        layer.add(left, forKey: "stretch.left")
        layer.add(width, forKey: "stretch.width")
    }

    private static let stretchLag: CGFloat = 0.2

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
        _ height: NSLayoutConstraint, to target: CGFloat, lifting lift: NSLayoutConstraint, by liftTarget: CGFloat,
        turning chevron: NSView, folded: Bool, animated: Bool, completion: @escaping () -> Void
    ) {
        chevron.wantsLayer = true
        guard let layer = chevron.layer else { return completion() }
        let turn = foldTurn(folded, in: layer.bounds)
        let from = layer.presentation()?.sublayerTransform ?? layer.sublayerTransform
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.sublayerTransform = turn
        CATransaction.commit()
        guard animated, !isReduceMotionEnabled() else {
            layer.removeAnimation(forKey: key("sublayerTransform"))
            height.animations = [:]
            height.constant = target
            lift.animations = [:]
            lift.constant = liftTarget
            return completion()
        }
        let spin = CABasicAnimation(keyPath: "sublayerTransform")
        spin.fromValue = NSValue(caTransform3D: from)
        spin.toValue = NSValue(caTransform3D: turn)
        spin.duration = pageSlideDuration
        spin.timingFunction = landingTiming
        layer.add(spin, forKey: key("sublayerTransform"))
        height.animations = [:]
        lift.animations = [:]
        NSAnimationContext.runAnimationGroup(
            { context in
                context.duration = pageSlideDuration
                context.timingFunction = landingTiming
                height.animator().constant = target
                lift.animator().constant = liftTarget
            }, completionHandler: landing(completion))
    }

    // Applied as a `sublayerTransform`, since AppKit resets a backing layer's `transform` whenever it moves the frame.
    static func foldTurn(_ folded: Bool, in bounds: CGRect) -> CATransform3D {
        var turn = CATransform3DMakeTranslation(bounds.midX, bounds.midY, 0)
        turn = CATransform3DRotate(turn, folded ? .pi / 2 : 0, 0, 0, 1)
        return CATransform3DTranslate(turn, -bounds.midX, -bounds.midY, 0)
    }

    /// Independent of `anchorPoint`, which AppKit may put at the center or a corner.
    static func centeredScale(_ scale: CGFloat, in bounds: CGRect) -> CATransform3D {
        self.scale(scale, about: CGPoint(x: bounds.midX, y: bounds.midY))
    }

    private static func scale(_ scale: CGFloat, about pivot: CGPoint) -> CATransform3D {
        var t = CATransform3DMakeTranslation(pivot.x, pivot.y, 0)
        t = CATransform3DScale(t, scale, scale, 1)
        return CATransform3DTranslate(t, -pivot.x, -pivot.y, 0)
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

    static func key(_ keyPath: String) -> String { "motion.\(keyPath)" }

    static func run(completion: (() -> Void)?, _ add: () -> Void) {
        CATransaction.begin()
        CATransaction.setCompletionBlock(completion.map(landing))
        add()
        CATransaction.commit()
    }
}
