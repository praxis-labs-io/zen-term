import AppKit

final class ShowcaseBrandStage: NSView, ThemeReapplying {
    private typealias TypeScale = ChromeType.Showcase
    private typealias Beat = Motion.Brand
    private typealias Size = ChromeMetrics.Brand
    private let halo = BrandHalo.make()
    private let glass = GlassStage()
    private let icon = BrandIcon()
    private let forge: BrandForge
    private let mark = CALayer()
    private let title: NSTextField
    private let detail: NSTextField
    private let actions: NSView
    private var playback: BrandPlayback
    private var link: CADisplayLink?
    private var tracking: NSTrackingArea?
    private var pointerY: CGFloat?
    private var light: BrandLight?
    private var drawnAge = 0.0
    private var landing: BrandLanding?
    private var leftAt: TimeInterval?
    private var iconRect = CGRect.zero
    override var isFlipped: Bool { true }

    init(
        title: String, subtitle: String, actions: NSView? = nil, entrance: BrandPlayback.Entrance = .full,
        lifetime: ShowcaseLifetime
    ) {
        self.title = NSTextField(wrappingLabelWithString: title)
        detail = NSTextField(wrappingLabelWithString: subtitle)
        self.title.isSelectable = false
        detail.isSelectable = false
        self.actions = actions ?? NSView()
        self.actions.isHidden = actions == nil
        playback = BrandPlayback(entrance)
        forge = BrandForge(entrance)
        super.init(frame: .zero)
        wantsLayer = true
        for art in [icon.layer, forge.layer] { mark.addSublayer(art) }
        for art in [halo, glass.layer, mark] { layer?.addSublayer(art) }
        for view in [self.title, detail, self.actions] {
            view.wantsLayer = true
            addSubview(view)
        }
        lifetime.onCancel { [weak self] in
            guard let self, landing == nil else { return }
            stop()
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(updatePlayback),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil)
        reapplyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NotificationCenter.default
        center.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        if let window, !playback.cancelled {
            center.addObserver(
                self, selector: #selector(updatePlayback), name: NSWindow.didChangeOcclusionStateNotification,
                object: window)
        }
        updatePlayback()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsLayout = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: .zero, options: [.activeInKeyWindow, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect], owner: self
        )
        tracking = area
        addTrackingArea(area)
    }

    override func mouseMoved(with event: NSEvent) {
        guard !actions.isHidden, landing == nil else { return }
        pointerY = convert(event.locationInWindow, from: nil).y
    }

    override func mouseExited(with event: NSEvent) { pointerY = nil }

    // False once Reduce Motion has stilled the cards, since no clock is left to land them.
    func leave() -> Bool {
        updatePlayback()
        guard !playback.settled else { return false }
        landing = BrandLanding()
        return true
    }

    func land(on landing: BrandLanding, lifetime: ShowcaseLifetime) {
        self.landing = landing
        landing.draw(Beat(age: 0, reduced: false))
        lifetime.onCancel { [weak self] in self?.finishLanding() }
    }

    private func finishLanding() {
        guard let landing else { return }
        self.landing = nil
        landing.settle()
        stop()
        removeFromSuperview()
    }

    private func stop() {
        playback.cancel(at: CACurrentMediaTime())
        link?.invalidate()
        link = nil
        NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        NSWorkspace.shared.notificationCenter.removeObserver(
            self, name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }

    @objc private func updatePlayback() {
        let visible = window?.occlusionState.contains(.visible) == true
        playback.update(visible: visible, reduced: Motion.isReduceMotionEnabled(), at: CACurrentMediaTime())
        if playback.settled && landing != nil { return finishLanding() }
        if playback.playing {
            guard link == nil else { return }
            let display = displayLink(target: self, selector: #selector(tick))
            link = display
            tick()
            display.add(to: .main, forMode: .common)
        } else {
            link?.invalidate()
            link = nil
            if playback.settled && !playback.cancelled { tick() }
        }
    }

    @objc private func tick() {
        let age = playback.age(at: CACurrentMediaTime())
        if landing != nil, leftAt == nil { leftAt = age }
        if let leftAt, age - leftAt > Beat.Leave.end { return finishLanding() }
        let isMoving = playback.entrance == .finish || leftAt != nil || age < Beat.Enter.end || isLightMoving
        let rate = isMoving ? Beat.entranceFPS : Beat.idleFPS
        if let link, link.preferredFrameRateRange.preferred != rate {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: rate, maximum: rate, preferred: rate)
        }
        render(Beat(age: age, reduced: playback.settled))
    }

    func reapplyTheme() {
        let chrome = Theme.current.chrome
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.backgroundColor = chrome.background.nsColor.cgColor
        BrandHalo.tint(halo)
        glass.palette = GlassPalette(chrome)
        forge.tint(chrome)
        icon.tint(chrome)
        CATransaction.commit()
        needsLayout = true
        updatePlayback()
    }

    override func layout() {
        super.layout()
        guard !bounds.isEmpty else { return }
        let chrome = Theme.current.chrome
        let width = min(bounds.width, max(480, bounds.height * 2))
        style(title, font: TypeScale.welcomeTitle(width), tracking: TypeScale.titleTracking, color: chrome.ink(.normal))
        style(
            detail, font: TypeScale.welcomeDetail(width), tracking: TypeScale.actionTracking, color: chrome.ink(.subtle)
        )
        let compact = bounds.height < Size.compactHeight
        let gap = compact ? 10 : min(34, max(20, bounds.height * 0.031))
        let space = actions.isHidden ? 0 : (compact ? Size.compactActionGap : Size.actionGap)
        let action = actions.fittingSize
        let copyHeight = gap + title.frame.height + Size.copyGap + detail.frame.height + space + action.height
        let side = min(
            Size.iconRange.upperBound, max(Size.iconRange.lowerBound, width * 0.18),
            max(64, bounds.height - copyHeight - 56))
        let top = max(32, round(bounds.height * 0.485 - (side + copyHeight) / 2))
        iconRect = CGRect(x: bounds.midX - side / 2, y: top, width: side, height: side)
        title.setFrameOrigin(CGPoint(x: Size.titleInset, y: round(iconRect.maxY + gap)))
        detail.setFrameOrigin(CGPoint(x: Size.titleInset, y: title.frame.maxY + Size.copyGap))
        actions.frame = CGRect(
            x: round(bounds.midX - action.width / 2), y: detail.frame.maxY + space,
            width: action.width, height: action.height)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let diameter = min(Size.haloLimit, bounds.width * 1.12)
        halo.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter / 2)
        halo.position = CGPoint(x: iconRect.midX, y: iconRect.midY)
        glass.fit(bounds, scale: window?.backingScaleFactor ?? 1)
        CATransaction.commit()
        tick()
    }

    private func style(_ label: NSTextField, font: NSFont, tracking: CGFloat, color: NSColor) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let text = NSAttributedString(
            string: label.stringValue,
            attributes: [
                .font: font, .foregroundColor: color, .kern: font.pointSize * tracking, .paragraphStyle: paragraph,
            ])
        if label.attributedStringValue != text { label.attributedStringValue = text }
        let width = max(1, bounds.width - 2 * Size.titleInset)
        let size = label.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        label.setFrameSize(CGSize(width: width, height: ceil(size.height)))
    }

    private func resolve(_ beat: Beat) {
        glass.layer.isHidden = true
        icon.draw(Beat(age: 0, reduced: true), icon: iconRect)
        let fade = beat.reduced ? 0 : beat.progress(Beat.hold, 0.46)
        icon.layer.opacity = Float(1 - fade)
        halo.opacity = Float(0.7 * (1 - fade))
        forge.release(beat, icon: icon.layer)
    }

    func render(_ beat: Motion.Brand) {
        guard !iconRect.isEmpty else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if playback.entrance == .finish { return resolve(beat) }
        let leave = leftAt.map { Beat(age: beat.age - $0, reduced: false) }
        let stays = 1 - (leave?.progress(0, Beat.Leave.words) ?? 0)
        if let leave { landing?.draw(leave) }
        halo.opacity = Float(0.53 * beat.progress(0, 1.6) * (1 - (leave?.progress(0, Beat.Leave.halo) ?? 0)))
        let panels = landing?.panels.map { convert($0.bounds, from: $0) } ?? []
        glass.draw(fans.cards(beat, lit: follow(beat), leave: leave, panels: panels))
        mark.opacity = Float(stays)
        icon.draw(beat, icon: iconRect)
        forge.draw(beat, icon: icon.layer)
        for (view, start, rise) in [
            (title as NSView, Beat.Enter.title, 12.0), (detail, Beat.Enter.detail, 10), (actions, Beat.Enter.action, 8),
        ] {
            let progress = beat.progress(start, Beat.Enter.wordSpan, curve: .unfold)
            view.layer?.opacity = Float(progress * stays)
            view.layer?.setAffineTransform(CGAffineTransform(translationX: 0, y: (1 - progress) * rise))
        }
    }

    private var fans: BrandFans { BrandFans(size: bounds.size, iconY: iconRect.midY) }

    private var litCard: Double { fans.card(at: pointerY ?? iconRect.midY) }

    private var isLightMoving: Bool { light.map { !$0.isSettled(on: litCard) } ?? false }

    private func follow(_ beat: Beat) -> Double {
        var light = light ?? BrandLight(card: litCard)
        if beat.reduced { light.settle(on: litCard) } else { light.follow(litCard, for: beat.age - drawnAge) }
        self.light = light
        drawnAge = beat.age
        return light.card
    }
}
