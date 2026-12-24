import AppKit

struct ColorSwatch: Equatable {
    let name: String
    let color: NSColor

    static func == (lhs: ColorSwatch, rhs: ColorSwatch) -> Bool {
        lhs.name == rhs.name && lhs.color.isEqual(rhs.color)
    }
}

final class ColorSwatchPicker: PickerAnchor {
    private final class Dot: NSView {
        let tooltip: TooltipHost
        var onPress: (() -> Void)?
        private let color: NSColor
        private let selectedRing = CALayer()

        init(swatch: ColorSwatch) {
            color = swatch.color
            tooltip = TooltipHost(label: swatch.name)
            super.init(frame: .zero)
            wantsLayer = true
            layer?.cornerRadius = ChromeMetrics.Radius.capsule(Self.diameter)
            layer?.backgroundColor = color.cgColor
            layer?.borderWidth = ChromeMetrics.Border.width
            layer?.borderColor = Theme.current.chrome.fill(alpha: ChromeTheme.swatchRing).cgColor
            selectedRing.cornerRadius = ChromeMetrics.Radius.capsule(Self.diameter + ChromeMetrics.Border.width * 2)
            selectedRing.borderWidth = ChromeMetrics.Border.width
            selectedRing.isHidden = true
            layer?.addSublayer(selectedRing)
            translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                widthAnchor.constraint(equalToConstant: Self.diameter),
                heightAnchor.constraint(equalToConstant: Self.diameter),
            ])
            setAccessibilityElement(true)
            setAccessibilityRole(.radioButton)
            setAccessibilityLabel(swatch.name)
        }

        static let diameter = ChromeMetrics.Height.sm

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        func setSelected(_ selected: Bool) {
            selectedRing.isHidden = !selected
            selectedRing.borderColor = Theme.current.chrome.foreground.nsColor.cgColor
            setAccessibilitySelected(selected)
        }

        override func layout() {
            super.layout()
            let inset = -ChromeMetrics.Border.width
            selectedRing.frame = bounds.insetBy(dx: inset, dy: inset)
        }

        override func accessibilityPerformPress() -> Bool {
            onPress?()
            return onPress != nil
        }
    }

    private final class MoreButton: NSView {
        var onPress: (() -> Void)?

        override func accessibilityPerformPress() -> Bool {
            onPress?()
            return onPress != nil
        }
    }

    private let swatches: [ColorSwatch]
    private let hiddenNames: Set<String>
    private let onChange: (String) -> Void
    private var selected: String
    private var dots: [(swatch: ColorSwatch, dot: Dot)] = []
    private let more = MoreButton()
    private let moreRing = CALayer()
    private let moreGlyph = NSTextField(labelWithString: "•••")

    init(
        swatches: [ColorSwatch], selectedName: String, hiddenNames: Set<String> = [],
        onChange: @escaping (String) -> Void
    ) {
        self.swatches = swatches
        self.selected = swatches.contains { $0.name == selectedName } ? selectedName : swatches.first?.name ?? ""
        self.hiddenNames = hiddenNames
        self.onChange = onChange
        super.init(style: .plain)
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
        setAccessibilityLabel("Color")
        setAccessibilityValue(selected)
        more.translatesAutoresizingMaskIntoConstraints = false
        more.setAccessibilityElement(true)
        more.setAccessibilityRole(.button)
        more.setAccessibilityLabel("More colors")
        more.onPress = { [weak self] in self?.openMore() }
        more.wantsLayer = true
        more.layer?.addSublayer(moreRing)
        moreGlyph.font = ChromeType.font(.caption, weight: .semibold)
        moreGlyph.textColor = Theme.current.chrome.ink(.subtle)
        moreGlyph.alignment = .center
        moreGlyph.translatesAutoresizingMaskIntoConstraints = false
        more.addSubview(moreGlyph)
        NSLayoutConstraint.activate([
            more.widthAnchor.constraint(equalToConstant: Dot.diameter),
            more.heightAnchor.constraint(equalToConstant: Dot.diameter),
            moreGlyph.leadingAnchor.constraint(equalTo: more.leadingAnchor),
            moreGlyph.trailingAnchor.constraint(equalTo: more.trailingAnchor),
            moreGlyph.centerYAnchor.constraint(equalTo: more.centerYAnchor),
        ])
        addSubview(more)
        more.isHidden = hiddenSwatches.isEmpty
        buildDots()
        heightAnchor.constraint(equalToConstant: Dot.diameter).isActive = true
        restyleDots()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var intrinsicContentSize: NSSize {
        let count = dots.count + (hiddenSwatches.isEmpty ? 0 : 1)
        let gap = count > 0 ? CGFloat(count - 1) * ChromeMetrics.Spacing.s6 : 0
        return NSSize(width: CGFloat(count) * Dot.diameter + gap, height: Dot.diameter)
    }

    var selectedName: String { selected }
    var visibleNames: [String] { swatches.filter { !hiddenNames.contains($0.name) }.map(\.name) }
    var hiddenNamesValue: Set<String> { hiddenNames }
    var dotNames: [String] { dots.map { $0.swatch.name } }
    var moreIsSelected: Bool { hiddenNames.contains(selected) }

    override func layout() {
        super.layout()
        moreRing.frame = more.bounds.insetBy(dx: -ChromeMetrics.Border.width, dy: -ChromeMetrics.Border.width)
        moreRing.cornerRadius = ChromeMetrics.Radius.capsule(Dot.diameter + ChromeMetrics.Border.width * 2)
    }

    override func restyle() {
        super.restyle()
        showFocusRing(hasKeyboardFocus)
    }

    override func reapplyTheme() {
        super.reapplyTheme()
        for entry in dots {
            entry.dot.layer?.borderColor = Theme.current.chrome.fill(alpha: ChromeTheme.swatchRing).cgColor
        }
        moreGlyph.textColor = Theme.current.chrome.ink(.subtle)
        restyleDots()
        showFocusRing(hasKeyboardFocus)
    }

    override func pointerDidArrive() {
        let point = convert(window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil)
        if let entry = dots.first(where: { $0.dot.frame.contains(point) }) {
            entry.dot.tooltip.show(from: self)
        } else if !hiddenSwatches.isEmpty, more.frame.contains(point) {
            TooltipHost(label: "More colors").show(from: self)
        }
    }

    override func hoverDidChange() {
        if !showsHover { TooltipPresenter.shared.hide(for: self) }
        restyleDots()
    }

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        switch KeyboardFocus.key(for: event) {
        case .left:
            select(relative: -1)
        case .right:
            select(relative: 1)
        case .activate:
            onChange(selected)
        case .tab(let shift) where onTab != nil || onBacktab != nil:
            shift ? onBacktab?() : onTab?()
        default:
            super.keyDown(with: event)
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        if let entry = dots.first(where: { $0.dot.frame.contains(point) }) {
            select(entry.swatch.name)
        } else if !hiddenSwatches.isEmpty, more.frame.contains(point) {
            openMore()
        }
    }

    override func accessibilityPerformPress() -> Bool {
        onChange(selected)
        return true
    }

    func setSelection(_ name: String) {
        guard swatches.contains(where: { $0.name == name }) else { return }
        selected = name
        setAccessibilityValue(selected)
        restyleDots()
    }

    private var visibleSwatches: [ColorSwatch] { swatches.filter { !hiddenNames.contains($0.name) } }
    private var hiddenSwatches: [ColorSwatch] { swatches.filter { hiddenNames.contains($0.name) } }

    private func buildDots() {
        var previous: NSView = self
        for swatch in visibleSwatches {
            let dot = Dot(swatch: swatch)
            dots.append((swatch, dot))
            dot.onPress = { [weak self] in self?.select(swatch.name) }
            addSubview(dot)
            let gap = previous === self ? 0 : ChromeMetrics.Spacing.s6
            NSLayoutConstraint.activate([
                dot.leadingAnchor.constraint(equalTo: previous.trailingAnchor, constant: gap),
                dot.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
            previous = dot
        }
        let gap = previous === self ? 0 : ChromeMetrics.Spacing.s6
        more.leadingAnchor.constraint(equalTo: previous.trailingAnchor, constant: gap).isActive = true
        more.centerYAnchor.constraint(equalTo: centerYAnchor).isActive = true
        more.trailingAnchor.constraint(equalTo: trailingAnchor).isActive = true
    }

    private func restyleDots() {
        for entry in dots { entry.dot.setSelected(entry.swatch.name == selected) }
        let moreSelected = hiddenNames.contains(selected)
        moreRing.isHidden = !moreSelected
        moreRing.borderColor = Theme.current.chrome.foreground.nsColor.cgColor
        setAccessibilityValue(selected)
    }

    private func select(relative delta: Int) {
        let all = swatches
        guard let index = all.firstIndex(where: { $0.name == selected }), !all.isEmpty else { return }
        select(all[(index + delta + all.count) % all.count].name)
    }

    private func select(_ name: String) {
        guard name != selected else { return onChange(name) }
        selected = name
        restyleDots()
        onChange(name)
    }

    private func openMore() {
        guard !isPopoverOpen else { return }
        let rows = hiddenSwatches.map { swatch in
            let row = ListRow(
                ListRow.Content(
                    title: swatch.name, leading: .swatch(swatch.color),
                    trailing: swatch.name == selected ? .check : nil)
            ) { [weak self] in
                self?.select(swatch.name)
                self?.closeList()
            }
            return ListPopover.Row(view: row, height: ChromeMetrics.Height.control)
        }
        popover.open(rows: rows)
    }
}
