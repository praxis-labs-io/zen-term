import AppKit

final class ShowcaseBrandStage: NSView, ThemeReapplying {
    private typealias TypeScale = ChromeType.Showcase
    private typealias Beat = Motion.Brand
    private typealias Size = ChromeMetrics.Brand
    private let halo = BrandHalo.make()
    private let ribbons = BrandRibbons()
    private let icon = BrandIcon()
    private let forge = BrandForge()
    private let title: NSTextField
    private let detail: NSTextField
    private let actions: NSView
    private var playback: BrandPlayback
    private var link: CADisplayLink?
    private var tracking: NSTrackingArea?
    private var aim = 0.0
    private var tilt = 0.0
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
        super.init(frame: .zero)
        wantsLayer = true
        for art in [halo, ribbons.layer, icon.layer, forge.layer] { layer?.addSublayer(art) }
        for view in [self.title, detail, self.actions] {
            view.wantsLayer = true
            addSubview(view)
        }
        lifetime.onCancel { [weak self] in self?.stop() }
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
        guard !actions.isHidden else { return }
        aim = convert(event.locationInWindow, from: nil).y / max(1, bounds.height) - 0.5
    }

    override func mouseExited(with event: NSEvent) { aim = 0 }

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
        let rate = age < Beat.idle ? Beat.entranceFPS : Beat.idleFPS
        if let link, link.preferredFrameRateRange.preferred != rate {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: rate, maximum: rate, preferred: rate)
        }
        tilt += (aim - tilt) * 0.065
        render(Beat(age: age, reduced: playback.settled))
    }

    func reapplyTheme() {
        let chrome = Theme.current.chrome
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.backgroundColor = chrome.background.nsColor.cgColor
        BrandHalo.tint(halo)
        ribbons.tint(chrome)
        let shine = chrome.background.isDark ? chrome.foreground : ChromeThemeDeriver.whiteGlyph
        forge.tint(chrome.accent.nsColor.cgColor, shine: shine.nsColor.cgColor)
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
        ribbons.layer.position = halo.position
        let scale = max(Size.minimumSilkWidth, bounds.width) / 1200
        ribbons.layer.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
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
        ribbons.layer.isHidden = true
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
        halo.opacity = beat.halo
        ribbons.draw(beat, tilt: tilt)
        icon.draw(beat, icon: iconRect)
        forge.draw(beat, icon: icon.layer, canvas: bounds.size)
        for (view, start, span, offset) in [
            (title as NSView, 2.02, 0.92, 13.0), (detail, 2.37, 0.92, 13.0), (actions, 3.1, 0.66, 8.0),
        ] {
            let progress = beat.progress(start, span, curve: .rise)
            view.layer?.opacity = Float(progress)
            view.layer?.setAffineTransform(CGAffineTransform(translationX: 0, y: (1 - progress) * offset))
        }
    }
}
