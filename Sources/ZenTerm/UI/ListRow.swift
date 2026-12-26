import AppKit

class ListRow: ControlView, ThemeReapplying {
    enum Leading: Equatable {
        case symbol(String)
        case swatch(NSColor)
        case spinner
        case process(ProcessIcon, style: GeneralConfig.IconStyle? = nil)
        case checkbox(Bool)
    }

    enum Trailing: Equatable {
        case check
        case keycap(String)
        case chevron
    }

    enum Nesting: Equatable {
        case none
        case indented
        // Each level's glyph starts where the parent's title does, under a parent that leads with the same glyph.
        case underTitle(levels: Int)
    }

    struct Content: Equatable {
        var title: String
        var subtitle: String?
        var subtitleTruncation: NSLineBreakMode
        var subtitleFace: ChromeType.Face
        var note: String?
        var titleSuffix: String?
        var leading: Leading?
        var trailing: Trailing?
        var ink: ChromeTheme.InkLevel
        var nesting: Nesting
        var leadingOnTitleLine: Bool
        // The subtitle's descent hangs into the bottom padding, so the row's ink sits as far from its bottom as its top.
        var trimsSubtitleDescent: Bool
        // The title takes the destructive role in place of its ink level.
        var isDestructive: Bool

        init(
            title: String, subtitle: String? = nil, subtitleTruncation: NSLineBreakMode = .byTruncatingTail,
            subtitleFace: ChromeType.Face = .text, note: String? = nil, titleSuffix: String? = nil,
            leading: Leading? = nil, trailing: Trailing? = nil,
            ink: ChromeTheme.InkLevel = .normal, nesting: Nesting = .none, leadingOnTitleLine: Bool = false,
            trimsSubtitleDescent: Bool = false, isDestructive: Bool = false
        ) {
            self.title = title
            self.subtitle = subtitle
            self.subtitleTruncation = subtitleTruncation
            self.subtitleFace = subtitleFace
            self.note = note
            self.titleSuffix = titleSuffix
            self.leading = leading
            self.trailing = trailing
            self.ink = ink
            self.nesting = nesting
            self.leadingOnTitleLine = leadingOnTitleLine
            self.trimsSubtitleDescent = trimsSubtitleDescent
            self.isDestructive = isDestructive
        }

        var nests: Bool { nesting != .none }
    }

    static let swatchSize: CGFloat = 10
    static let checkboxSize = IconBadge.Size.small.side
    static let checkboxInset = (ChromeMetrics.Height.control - checkboxSize) / 2
    private static let checkboxGlyph = ChromeMetrics.Icon.sm
    private static let symbolColumn: CGFloat = ChromeMetrics.Icon.md
    private static let noteMaxWidth: CGFloat = 96
    private static let nestStep: CGFloat = ChromeMetrics.Spacing.s16
    private static let lineGap: CGFloat = ChromeMetrics.Spacing.s2
    private static let tallPadding: CGFloat = ChromeMetrics.Spacing.s6

    var tooltip: TooltipHost?
    private weak var subtitleLine: NSTextField?
    private let subtitleTip = TooltipHost(label: "")
    var onChoose: () -> Void
    var onSecondaryClick: (() -> Void)?
    var onSpace: (() -> Void)?
    // The pointer moves a list's cursor instead of filling its own row, or two rows would look chosen.
    var onPointerEnter: (() -> Void)? {
        didSet { refreshFill() }
    }
    var focusesOnClick = false
    var isHighlighted = false {
        didSet {
            guard isHighlighted != oldValue else { return }
            fillSlide?.rowMark(.highlight, didChangeOn: self)
            refreshFill()
        }
    }
    var isCurrent = false {
        didSet {
            guard isCurrent != oldValue else { return }
            refreshAccessibilitySelected()
            fillSlide?.rowMark(.current, didChangeOn: self)
            refreshFill()
        }
    }
    weak var fillSlide: RowFillSlide?
    // A list that keeps one highlight shows its focus as a stronger current fill, never as a fill of its own.
    var focusStrengthensCurrent = false {
        didSet { fillSlide?.rowMarksDidChange(self) }
    }
    private var accessoryViews: [NSView] = []
    var accessories: [NSView] {
        get { accessoryViews }
        set {
            accessoryViews = newValue
            rebuild()
        }
    }
    var footnote: NSView? {
        didSet {
            guard footnote !== oldValue else { return }
            oldValue?.removeFromSuperview()
            placeFootnote()
            refreshInsets()
        }
    }
    private(set) var content: Content
    private(set) var isTakingKeyboardFocus = false
    private(set) var isPressed = false
    private let stack = NSStackView()
    // Kept across rebuilds, so a row that re-renders on hover keeps the label its layout and callers hold.
    private let titleLabel = NSTextField(labelWithString: "")
    private var renameField: InlineRenameField?

    var isRenamingTitle: Bool { renameField != nil }

    func beginRenamingTitle(placeholder: String, onFinish: @escaping (String?, Bool) -> Void) {
        if let renameField { return renameField.focus() }
        hideTooltip()
        let field = InlineRenameField(
            title: title, placeholder: placeholder, font: titleLabel.font, alignment: .left
        ) { [weak self] name, refocus in
            guard let self else { return }
            self.renameField?.removeFromSuperview()
            self.renameField = nil
            self.titleLabel.alphaValue = 1
            onFinish(name, refocus)
        }
        renameField = field
        titleLabel.alphaValue = 0
        addSubview(field, positioned: .above, relativeTo: nil)
        needsLayout = true
        layoutSubtreeIfNeeded()
        field.focus()
    }

    func cancelRenamingTitle() { renameField?.cancel() }

    override func layout() {
        super.layout()
        guard let renameField else { return }
        var frame = titleLabel.convert(titleLabel.bounds, to: self)
        let trailing = stack.views(in: .trailing).first
        let end = trailing.map { $0.convert($0.bounds, to: self).minX - stack.spacing } ?? stack.frame.maxX
        frame.size.width = max(frame.width, end - frame.minX)
        renameField.frame = frame
    }

    func hitsRenameField(_ view: NSView) -> Bool { renameField.map(view.isDescendant) == true }
    // Sits after the title and its suffix on the title's first baseline, so it must report one.
    private let titleAccessory: NSView?
    // Kept across rebuilds too, or a theme change restarts its animation from the first frame.
    private lazy var spinner: Spinner = {
        let spinner = Spinner()
        spinner.isSpinning = true
        return spinner
    }()
    // Kept too, so a program change crossfades the mark rather than swapping in a new chip.
    private var processBadge: IconBadge?
    private(set) weak var leadingGlyph: NSView?
    private lazy var stackLeading = stack.leadingAnchor.constraint(equalTo: leadingAnchor)
    private lazy var stackTop = stack.topAnchor.constraint(equalTo: topAnchor)
    private lazy var stackBottom = stack.bottomAnchor.constraint(equalTo: bottomAnchor)
    private lazy var stackTrailing = stack.trailingAnchor.constraint(
        equalTo: trailingAnchor, constant: -ChromeMetrics.Spacing.controlInset)
    // A keycap sits as far from the row's trailing edge as from its top and bottom, at any row height.
    private lazy var keycapTrailing: [NSLayoutConstraint] = {
        let gap = NSLayoutGuide()
        addLayoutGuide(gap)
        let width = gap.widthAnchor.constraint(
            equalTo: heightAnchor, multiplier: 0.5, constant: -ChromeMetrics.Height.xs / 2)
        width.priority = .required - 1
        return [
            gap.leadingAnchor.constraint(equalTo: stack.trailingAnchor),
            gap.trailingAnchor.constraint(equalTo: trailingAnchor),
            width,
        ]
    }()
    private var footnoteBottom: NSLayoutConstraint?
    // Pinned again on every rebuild: moving the title into a new lines stack drops constraints on it.
    private var titleLineViews: [NSView] = []
    private var titleLinePins: [NSLayoutConstraint] = []
    private var nestIndent: CGFloat = 0

    var title: String { content.title }

    var trimmedSubtitleDescent: CGFloat {
        guard content.trimsSubtitleDescent, content.subtitle != nil, let subtitleLine else { return 0 }
        let scale = window?.backingScaleFactor ?? 2
        return (subtitleLine.lastBaselineOffsetFromBottom * scale).rounded() / scale
    }

    var processBadgeForTesting: IconBadge? {
        guard case .process = content.leading else { return nil }
        return processBadge
    }

    init(
        _ content: Content, accessories: [NSView] = [], titleAccessory: NSView? = nil,
        onChoose: @escaping () -> Void
    ) {
        self.titleAccessory = titleAccessory
        self.content = content
        self.accessoryViews = accessories
        self.onChoose = onChoose
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = ChromeMetrics.Radius.control
        setAccessibilityElement(true)
        setAccessibilityRole(.menuItem)

        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = ChromeMetrics.Spacing.s8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([stackLeading, stackTop, stackBottom])
        setAccessibilityLabel(content.title)
        refreshAccessibilitySelected()
        rebuild()
        refreshFill()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func render(_ content: Content, accessories: [NSView]? = nil) {
        let accessoriesChange = accessories.map { !$0.elementsEqual(self.accessories, by: ===) } ?? false
        guard content != self.content || accessoriesChange else { return }
        if let accessories, accessoriesChange { accessoryViews = accessories }
        self.content = content
        setAccessibilityLabel(content.title)
        refreshAccessibilitySelected()
        rebuild()
    }

    func reapplyTheme() {
        rebuild()
        refreshFill()
        renameField?.reapplyTheme()
    }

    func centerOnTitleLine(_ views: [NSView]) {
        titleLineViews = views
        pinTitleLine()
    }

    private func pinTitleLine() {
        NSLayoutConstraint.deactivate(titleLinePins)
        titleLinePins = titleLineViews.map { $0.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor) }
        NSLayoutConstraint.activate(titleLinePins)
    }

    private func refreshAccessibilitySelected() {
        setAccessibilitySelected(isCurrent || content.trailing == .check || content.leading == .checkbox(true))
    }

    private(set) var buildsForTesting = 0

    private func rebuild() {
        buildsForTesting += 1
        let chrome = Theme.current.chrome

        let glyph = content.leading.map { leadingView($0, chrome) }
        leadingGlyph = glyph
        nestIndent = Self.nestIndent(content.nesting, glyph: glyph)
        var lead: [NSView] = []
        if content.leadingOnTitleLine, content.subtitle != nil, let glyph {
            lead.append(titleView(chrome, leading: glyph))
        } else {
            if let glyph { lead.append(glyph) }
            lead.append(titleView(chrome))
        }

        var trail: [NSView] = accessoryViews
        if let note = content.note {
            let label = NSTextField(labelWithString: note)
            label.font = ChromeType.font(.caption)
            label.textColor = chrome.ink(.muted)
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
            label.widthAnchor.constraint(lessThanOrEqualToConstant: Self.noteMaxWidth).isActive = true
            trail.append(label)
        }
        if let trailing = content.trailing { trail.append(Self.trailingView(trailing, chrome)) }

        stack.setViews(lead, in: .leading)
        stack.setViews(trail, in: .trailing)
        if lead.count > 1 { stack.setCustomSpacing(ChromeMetrics.Spacing.s6, after: lead[0]) }
        for view in trail.dropLast() { stack.setCustomSpacing(ChromeMetrics.Spacing.s6, after: view) }
        refreshInsets()
        pinTitleLine()
    }

    private func titleView(_ chrome: ChromeTheme, leading glyph: NSView? = nil) -> NSView {
        let title = titleLabel
        title.stringValue = content.title
        title.font = ChromeType.font(content.nests ? .small : .body)
        title.textColor = content.isDestructive ? chrome.destructive.nsColor : chrome.ink(content.ink)
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let head = titleLine(title, chrome)
        guard let subtitle = content.subtitle else { return head }

        let line = NSTextField(labelWithString: subtitle)
        subtitleLine = line
        line.font = ChromeType.font(.caption, face: content.subtitleFace)
        line.textColor = chrome.ink(.muted)
        line.lineBreakMode = content.subtitleTruncation
        line.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let lines = NSStackView(views: [
            glyph.map { Self.titleLine(leading: $0, title: head) } ?? head,
            glyph.map { Self.indented(line, past: $0) } ?? line,
        ])
        lines.orientation = .vertical
        lines.alignment = .leading
        lines.spacing = Self.lineGap
        lines.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        lines.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return lines
    }

    // No gap before the accessory: its own padding spaces it and keeps its click target off the text.
    private func titleLine(_ title: NSTextField, _ chrome: ChromeTheme) -> NSView {
        let suffix = content.titleSuffix.map { text in
            let label = NSTextField(labelWithString: text)
            label.font = ChromeType.font(.caption)
            label.textColor = chrome.ink(.muted)
            label.setContentHuggingPriority(.required, for: .horizontal)
            label.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
            return label
        }
        let after = [suffix, titleAccessory].compactMap { $0 }
        guard !after.isEmpty else { return title }
        let line = NSStackView(views: [title] + after)
        line.orientation = .horizontal
        line.alignment = .firstBaseline
        line.spacing = Self.titleLineGap
        if titleAccessory != nil { line.setCustomSpacing(0, after: suffix ?? title) }
        line.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        line.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return line
    }

    // The second line starts where the title's text does, not under the glyph.
    private static func indented(_ line: NSTextField, past glyph: NSView) -> NSView {
        let inset = NSStackView(views: [line])
        inset.edgeInsets = NSEdgeInsets(top: 0, left: glyph.fittingSize.width + titleLineGap, bottom: 0, right: 0)
        inset.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        inset.setContentHuggingPriority(.defaultLow, for: .horizontal)
        inset.setHuggingPriority(.defaultLow - 1, for: .vertical)
        return inset
    }

    private static let titleLineGap = ChromeMetrics.Spacing.s6

    private static func nestIndent(_ nesting: Nesting, glyph: NSView?) -> CGFloat {
        switch nesting {
        case .none: return 0
        case .indented: return nestStep
        case .underTitle(let levels): return CGFloat(levels) * ((glyph?.fittingSize.width ?? 0) + titleLineGap)
        }
    }

    private static func titleLine(leading glyph: NSView, title: NSView) -> NSView {
        let line = NSStackView(views: [glyph, title])
        line.orientation = .horizontal
        line.alignment = .centerY
        line.spacing = titleLineGap
        line.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        line.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return line
    }

    // A checkbox sits as far from the row's leading edge as from its top and bottom, the way a tab holds its chip.
    private var leadingInset: CGFloat {
        content.leading == .checkbox(true) || content.leading == .checkbox(false)
            ? Self.checkboxInset : ChromeMetrics.Spacing.controlInset
    }

    // A one-line row centers in the height its owner gives it; a taller row pads itself.
    private func refreshInsets() {
        let pad = content.subtitle != nil || footnote != nil ? Self.tallPadding : 0
        stackLeading.constant = leadingInset + nestIndent
        stackTop.constant = pad
        stackBottom.constant = trimmedSubtitleDescent - pad
        footnoteBottom?.constant = -pad
        pinTrailing()
    }

    private func pinTrailing() {
        guard case .keycap = content.trailing else {
            NSLayoutConstraint.deactivate(keycapTrailing)
            stackTrailing.isActive = true
            return
        }
        stackTrailing.isActive = false
        NSLayoutConstraint.activate(keycapTrailing)
    }

    private func placeFootnote() {
        footnoteBottom = nil
        guard let footnote else {
            stackBottom.isActive = true
            return
        }
        stackBottom.isActive = false
        footnote.translatesAutoresizingMaskIntoConstraints = false
        addSubview(footnote)
        let bottom = footnote.bottomAnchor.constraint(equalTo: bottomAnchor)
        footnoteBottom = bottom
        NSLayoutConstraint.activate([
            footnote.leadingAnchor.constraint(equalTo: stack.leadingAnchor),
            footnote.trailingAnchor.constraint(equalTo: stack.trailingAnchor),
            footnote.topAnchor.constraint(equalTo: stack.bottomAnchor, constant: Self.lineGap),
            bottom,
        ])
    }

    private func leadingView(_ leading: Leading, _ chrome: ChromeTheme) -> NSView {
        switch leading {
        case .spinner:
            return spinner
        case .process(let process, let style):
            if let processBadge {
                processBadge.style = style
                processBadge.show(process)
                processBadge.reapplyTheme()
                return processBadge
            }
            let badge = IconBadge(process: process, size: .small, style: style)
            processBadge = badge
            return badge
        case .symbol, .swatch, .checkbox:
            return Self.leadingGlyph(leading, chrome)
        }
    }

    // A row keeps its spinner and chip across rebuilds; a control showing a leading on its own builds one each time.
    static func leadingGlyph(_ leading: Leading, _ chrome: ChromeTheme) -> NSView {
        switch leading {
        case .symbol(let name):
            let icon = NSImageView()
            icon.image = IconCatalog.image(name, pointSize: ChromeMetrics.Icon.sm, weight: .regular)
            icon.contentTintColor = chrome.ink(.subtle)
            icon.widthAnchor.constraint(equalToConstant: Self.symbolColumn).isActive = true
            return icon
        case .swatch(let color):
            let dot = NSView()
            dot.wantsLayer = true
            dot.layer?.cornerRadius = ChromeMetrics.Radius.capsule(Self.swatchSize)
            dot.layer?.backgroundColor = color.cgColor
            dot.layer?.borderWidth = ChromeMetrics.Border.width
            dot.layer?.borderColor = chrome.fill(alpha: ChromeTheme.swatchRing).cgColor
            NSLayoutConstraint.activate([
                dot.widthAnchor.constraint(equalToConstant: Self.swatchSize),
                dot.heightAnchor.constraint(equalToConstant: Self.swatchSize),
            ])
            return dot
        case .spinner:
            let spinner = Spinner()
            spinner.isSpinning = true
            return spinner
        case .process(let process, let style):
            return IconBadge(process: process, size: .small, style: style)
        case .checkbox(let isChecked):
            return checkbox(isChecked, chrome)
        }
    }

    // Checked fills with the deepened accent a Solid chip uses, under the same white check; unchecked is an empty box.
    private static func checkbox(_ isChecked: Bool, _ chrome: ChromeTheme) -> NSView {
        let box = NSView()
        box.wantsLayer = true
        box.layer?.cornerRadius = ChromeMetrics.Radius.icon(checkboxSize)
        box.layer?.cornerCurve = .continuous
        box.setAccessibilityElement(false)
        NSLayoutConstraint.activate([
            box.widthAnchor.constraint(equalToConstant: checkboxSize),
            box.heightAnchor.constraint(equalToConstant: checkboxSize),
        ])
        guard isChecked else {
            box.layer?.borderWidth = ChromeMetrics.Border.width
            box.layer?.borderColor = chrome.ink(.muted).cgColor
            return box
        }
        box.layer?.backgroundColor = chrome.deepened(chrome.accentSlot).nsColor.cgColor
        let check = NSImageView()
        check.translatesAutoresizingMaskIntoConstraints = false
        check.image = BrandMark.image("check")
        check.imageScaling = .scaleProportionallyUpOrDown
        check.contentTintColor = ChromeThemeDeriver.whiteGlyph.nsColor
        box.addSubview(check)
        NSLayoutConstraint.activate([
            check.widthAnchor.constraint(equalToConstant: checkboxGlyph),
            check.heightAnchor.constraint(equalToConstant: checkboxGlyph),
            check.centerXAnchor.constraint(equalTo: box.centerXAnchor),
            check.centerYAnchor.constraint(equalTo: box.centerYAnchor),
        ])
        return box
    }

    private static func trailingView(_ trailing: Trailing, _ chrome: ChromeTheme) -> NSView {
        switch trailing {
        case .check:
            let check = NSImageView()
            check.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)
            check.symbolConfiguration = .init(pointSize: ChromeMetrics.Icon.sm, weight: .semibold)
            check.contentTintColor = chrome.ink(.normal)
            return check
        case .keycap(let shortcut):
            return KeycapView(shortcut: shortcut)
        case .chevron:
            let chevron = NSImageView()
            chevron.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)
            chevron.symbolConfiguration = .init(pointSize: ChromeMetrics.Icon.sm, weight: .semibold)
            chevron.contentTintColor = chrome.ink(.muted)
            return chevron
        }
    }

    override var showsHover: Bool { super.showsHover && onPointerEnter == nil }

    var restingFill: NSColor {
        let chrome = Theme.current.chrome
        let highlighted = fillSlide?.marks(self, with: .highlight) ?? isHighlighted
        let current = fillSlide?.marks(self, with: .current) ?? isCurrent
        let marked = highlighted || current
        let focused =
            showsHover
            || (focusStrengthensCurrent
                ? current && (fillSlide?.holdsKeyboardFocus ?? hasKeyboardFocus)
                : fillSlide?.marks(self, with: .focus) ?? hasKeyboardFocus)
        switch (focused, marked) {
        case (true, true): return chrome.fill(.hover, over: .active)
        case (true, false): return chrome.fill(.hover)
        case (false, true): return chrome.fill(.active)
        case (false, false): return .clear
        }
    }

    func refreshFill() { easeFill(restingFill) }

    func snapRestingFill() { snapFill(restingFill) }

    // The slide takes over this row's fill where it stands, so a fill that looks unchanged over it can cut to it.
    func passFillToSlide(_ slid: CGColor) {
        let resting = restingFill
        let painted = layer?.backgroundColor ?? NSColor.clear.cgColor
        let looksUnchanged = Self.looksSame(Self.stacking(resting.cgColor, on: slid), painted)
        if resting.alphaComponent == 0 || looksUnchanged { snapFill(resting) } else { easeFill(resting) }
    }

    func takeFill(fromSlide color: CGColor) {
        let resting = restingFill
        let shown = Self.stacking(layer?.backgroundColor, on: color)
        if Self.looksSame(resting.cgColor, shown) { snapFill(resting) } else { easeFill(resting, from: shown) }
    }

    // A slide's layer sits under its row, so the eye sees the row's own fill stacked on the slide's.
    private static func stacking(_ own: CGColor?, on slid: CGColor) -> CGColor {
        guard let own, own.alpha > 0 else { return slid }
        return own.copy(alpha: own.alpha + slid.alpha * (1 - own.alpha)) ?? slid
    }

    private static func looksSame(_ a: CGColor, _ b: CGColor) -> Bool {
        guard let x = a.components, let y = b.components, x.count == y.count else { return a == b }
        return zip(x, y).allSatisfy { abs($0 - $1) < 0.001 }
    }

    // AppKit promotes any clicked view that accepts, so a keyboard-only row accepts only in `takeKeyboardFocus`.
    override var acceptsFirstResponder: Bool { focusesOnClick || isTakingKeyboardFocus }

    func takeKeyboardFocus() {
        isTakingKeyboardFocus = true
        window?.makeFirstResponder(self)
        isTakingKeyboardFocus = false
    }

    override func focusDidChange() {
        fillSlide?.rowMark(.focus, didChangeOn: self)
        refreshFill()
    }

    override func hoverDidChange() {
        if !isHovered {
            hideTooltip()
        } else if !isHoverSuppressed {
            onPointerEnter?()
        }
        if isHoverSuppressed { hideTooltip() }
        refreshFill()
    }

    // A truncated subtitle shows in full on hover, unless the owner gave the row a tooltip of its own.
    private var hoverTooltip: TooltipHost? {
        if let tooltip { return tooltip }
        guard let line = subtitleLine, line.bounds.width < line.intrinsicContentSize.width else { return nil }
        subtitleTip.label = line.stringValue
        return subtitleTip
    }

    private func hideTooltip() { TooltipPresenter.shared.hide(for: self) }

    override func pointerDidArrive() {
        if !isRenamingTitle { hoverTooltip?.show(from: self) }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { hideTooltip() }
        fillSlide?.rowMarksDidChange(self)
        if window != nil { snapRestingFill() }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        refreshInsets()
    }

    override func mouseDown(with event: NSEvent) {
        TooltipPresenter.shared.dismiss()
        if event.modifierFlags.contains(.control), let onSecondaryClick { return onSecondaryClick() }
        isPressed = true
        if focusesOnClick { window?.makeFirstResponder(self) }
    }

    // A press that became a drag is no click, wherever it is released.
    func abandonPress() { isPressed = false }

    override func rightMouseDown(with event: NSEvent) {
        guard let onSecondaryClick else { return super.rightMouseDown(with: event) }
        TooltipPresenter.shared.dismiss()
        onSecondaryClick()
    }

    override func keyDown(with event: NSEvent) {
        guard let onSpace, KeyboardFocus.key(for: event) == .activate, KeyboardFocus.isSpace(event) else {
            return super.keyDown(with: event)
        }
        if !event.isARepeat { onSpace() }
    }

    // A control inside the row that acts on its press passes the release up the responder chain to here.
    override func mouseUp(with event: NSEvent) {
        guard isPressed else { return }
        isPressed = false
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onChoose()
    }

    override func accessibilityPerformPress() -> Bool {
        onChoose()
        return true
    }
}
