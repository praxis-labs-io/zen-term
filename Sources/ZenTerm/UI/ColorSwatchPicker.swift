import AppKit

struct ColorSwatch: Equatable {
    let name: String
    let color: NSColor

    static func == (lhs: ColorSwatch, rhs: ColorSwatch) -> Bool {
        lhs.name == rhs.name && lhs.color.isEqual(rhs.color)
    }
}

struct ColorSwatchSelection: Equatable {
    let names: [String]
    let hiddenNames: Set<String>
    private(set) var selectedIndex: Int
    private(set) var cursorIndex: Int

    init(names: [String], selectedName: String, hiddenNames: Set<String> = []) {
        self.names = names
        self.hiddenNames = hiddenNames
        let index = names.firstIndex(of: selectedName) ?? 0
        selectedIndex = min(index, max(names.count - 1, 0))
        cursorIndex = selectedIndex
    }

    var selectedName: String? { names.indices.contains(selectedIndex) ? names[selectedIndex] : nil }
    var cursorName: String? { names.indices.contains(cursorIndex) ? names[cursorIndex] : nil }
    var selectedIsHidden: Bool { selectedName.map(hiddenNames.contains) ?? false }
    var cursorIsHidden: Bool { cursorName.map(hiddenNames.contains) ?? false }

    mutating func move(_ delta: Int) -> Bool {
        let next = cursorIndex + delta
        guard names.indices.contains(next) else { return false }
        cursorIndex = next
        return true
    }

    mutating func selectCursor() -> String? {
        guard names.indices.contains(cursorIndex) else { return nil }
        selectedIndex = cursorIndex
        return names[cursorIndex]
    }

    mutating func select(_ name: String) -> Bool {
        guard let index = names.firstIndex(of: name) else { return false }
        selectedIndex = index
        cursorIndex = index
        return true
    }
}

final class ColorSwatchPicker: PickerAnchor {
    private class TooltipTarget: NSView {
        let tooltip: TooltipHost
        var onPress: (() -> Void)?

        init(tooltip: TooltipHost) {
            self.tooltip = tooltip
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func accessibilityPerformPress() -> Bool {
            onPress?()
            return onPress != nil
        }

        override func mouseDown(with event: NSEvent) { onPress?() }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(
                NSTrackingArea(
                    rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow], owner: self, userInfo: nil))
        }

        override func mouseEntered(with event: NSEvent) { tooltip.show(from: self) }
        override func mouseExited(with event: NSEvent) { tooltip.hide(from: self) }
    }

    private final class Dot: TooltipTarget {
        private let color: NSColor
        private let selectedRing = CALayer()
        private let cursorRing = CALayer()

        init(swatch: ColorSwatch) {
            color = swatch.color
            super.init(tooltip: TooltipHost(label: swatch.name))
            wantsLayer = true
            layer?.cornerRadius = ChromeMetrics.Radius.capsule(Self.diameter)
            layer?.backgroundColor = color.cgColor
            layer?.borderWidth = ChromeMetrics.Border.width
            layer?.borderColor = Theme.current.chrome.fill(alpha: ChromeTheme.swatchRing).cgColor
            for ring in [selectedRing, cursorRing] {
                ring.cornerRadius = ChromeMetrics.Radius.capsule(Self.diameter + ChromeMetrics.Border.width * 2)
                ring.borderWidth = ChromeMetrics.Border.width
                ring.isHidden = true
                layer?.addSublayer(ring)
            }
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

        func setState(selected: Bool, cursor: Bool) {
            selectedRing.isHidden = !selected
            cursorRing.isHidden = !cursor
            selectedRing.borderColor = Theme.current.chrome.foreground.nsColor.cgColor
            cursorRing.borderColor = Theme.current.chrome.focusRing.cgColor
            setAccessibilitySelected(selected)
        }

        override func layout() {
            super.layout()
            let inset = -ChromeMetrics.Border.width
            selectedRing.frame = bounds.insetBy(dx: inset, dy: inset)
            cursorRing.frame = bounds.insetBy(dx: inset * 2, dy: inset * 2)
        }
    }

    private final class MoreButton: TooltipTarget {
        private let selectedRing = CALayer()
        private let cursorRing = CALayer()
        private let glyph = NSTextField(labelWithString: "•••")

        init() {
            super.init(tooltip: TooltipHost(label: "More colors"))
            translatesAutoresizingMaskIntoConstraints = false
            wantsLayer = true
            for ring in [selectedRing, cursorRing] {
                ring.cornerRadius = ChromeMetrics.Radius.capsule(Dot.diameter + ChromeMetrics.Border.width * 2)
                ring.borderWidth = ChromeMetrics.Border.width
                ring.isHidden = true
                layer?.addSublayer(ring)
            }
            glyph.font = ChromeType.font(.caption, weight: .semibold)
            glyph.alignment = .center
            glyph.translatesAutoresizingMaskIntoConstraints = false
            addSubview(glyph)
            NSLayoutConstraint.activate([
                widthAnchor.constraint(equalToConstant: Dot.diameter),
                heightAnchor.constraint(equalToConstant: Dot.diameter),
                glyph.leadingAnchor.constraint(equalTo: leadingAnchor),
                glyph.trailingAnchor.constraint(equalTo: trailingAnchor),
                glyph.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
            setAccessibilityElement(true)
            setAccessibilityRole(.button)
            setAccessibilityLabel("More colors")
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        func setState(selected: Bool, cursor: Bool, swatch: ColorSwatch?, chrome: ChromeTheme) {
            layer?.backgroundColor = swatch?.color.cgColor
            layer?.borderWidth = ChromeMetrics.Border.width
            layer?.borderColor = chrome.fill(alpha: ChromeTheme.swatchRing).cgColor
            glyph.textColor = chrome.ink(.subtle)
            selectedRing.isHidden = !selected
            cursorRing.isHidden = !cursor
            selectedRing.borderColor = chrome.foreground.nsColor.cgColor
            cursorRing.borderColor = chrome.focusRing.cgColor
            setAccessibilityLabel(swatch.map { "More colors, \($0.name)" } ?? "More colors")
        }

        override func layout() {
            super.layout()
            let inset = -ChromeMetrics.Border.width
            selectedRing.frame = bounds.insetBy(dx: inset, dy: inset)
            cursorRing.frame = bounds.insetBy(dx: inset * 2, dy: inset * 2)
        }
    }

    private let swatches: [ColorSwatch]
    private let hiddenNames: Set<String>
    private let onChange: (String) -> Void
    private var selection: ColorSwatchSelection
    private var dots: [(swatch: ColorSwatch, dot: Dot)] = []
    private var moreRows: [ListRow] = []
    private var moreHighlight = 0
    private let more = MoreButton()

    init(
        swatches: [ColorSwatch], selectedName: String, hiddenNames: Set<String> = [],
        onChange: @escaping (String) -> Void
    ) {
        self.swatches = swatches
        self.hiddenNames = hiddenNames
        self.selection = ColorSwatchSelection(
            names: swatches.map(\.name), selectedName: selectedName, hiddenNames: hiddenNames)
        self.onChange = onChange
        super.init(style: .plain)
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
        setAccessibilityLabel("Color")
        addSubview(more)
        more.onPress = { [weak self] in
            guard let self else { return }
            self.window?.makeFirstResponder(self)
            self.openMore()
        }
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

    var selectedName: String { selection.selectedName ?? "" }

    override func restyle() {
        super.restyle()
        showFocusRing(hasKeyboardFocus)
    }

    override func focusDidChange() {
        super.focusDidChange()
        restyleDots()
    }

    override func reapplyTheme() {
        super.reapplyTheme()
        for entry in dots {
            entry.dot.layer?.borderColor = Theme.current.chrome.fill(alpha: ChromeTheme.swatchRing).cgColor
        }
        restyleDots()
    }

    override var acceptsFirstResponder: Bool { true }

    override func listKeyDown(_ key: KeyboardFocus.Key?) {
        guard isPopoverOpen, !moreRows.isEmpty else { return }
        switch key {
        case .up: moveMoreHighlight(-1)
        case .down: moveMoreHighlight(1)
        case .activate:
            select(hiddenSwatches[moreHighlight].name)
            closeList()
        default: break
        }
    }

    private func moveMoreHighlight(_ delta: Int) {
        let next = moreHighlight + delta
        guard moreRows.indices.contains(next) else { return }
        moreHighlight = next
        for (index, row) in moreRows.enumerated() { row.isHighlighted = index == moreHighlight }
        popover.reveal(moreRows[moreHighlight])
    }

    override func keyDown(with event: NSEvent) {
        guard !isPopoverOpen else {
            listKeyDown(KeyboardFocus.key(for: event))
            return
        }
        switch KeyboardFocus.key(for: event) {
        case .left where selection.cursorIndex == 0 && onArrowLeft != nil:
            onArrowLeft?()
        case .left:
            moveCursor(-1)
        case .right:
            moveCursor(1)
        case .up: onArrowUp?()
        case .down: onArrowDown?()
        case .activate:
            commitCursor()
        case .tab(let shift) where onTab != nil || onBacktab != nil:
            shift ? onBacktab?() : onTab?()
        default:
            super.keyDown(with: event)
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, alphaValue > 0 else { return nil }
        let local = convert(point, from: superview)
        if let dot = dots.first(where: { $0.dot.frame.contains(local) }) { return dot.dot }
        if !hiddenSwatches.isEmpty, more.frame.contains(local) { return more }
        return bounds.contains(local) ? self : nil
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
        commitCursor()
        return true
    }

    func setSelection(_ name: String) {
        guard selection.select(name) else { return }
        restyleDots()
    }

    private var visibleSwatches: [ColorSwatch] { swatches.filter { !hiddenNames.contains($0.name) } }
    private var hiddenSwatches: [ColorSwatch] { swatches.filter { hiddenNames.contains($0.name) } }

    private func buildDots() {
        var previous: NSView = self
        for swatch in visibleSwatches {
            let dot = Dot(swatch: swatch)
            dots.append((swatch, dot))
            dot.onPress = { [weak self] in
                guard let self else { return }
                self.window?.makeFirstResponder(self)
                self.select(swatch.name)
            }
            addSubview(dot)
            let leading = previous === self ? leadingAnchor : previous.trailingAnchor
            let gap = previous === self ? 0 : ChromeMetrics.Spacing.s6
            NSLayoutConstraint.activate([
                dot.leadingAnchor.constraint(equalTo: leading, constant: gap),
                dot.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
            previous = dot
        }
        guard !hiddenSwatches.isEmpty else {
            previous.trailingAnchor.constraint(equalTo: trailingAnchor).isActive = true
            return
        }
        let leading = previous === self ? leadingAnchor : previous.trailingAnchor
        let gap = previous === self ? 0 : ChromeMetrics.Spacing.s6
        more.leadingAnchor.constraint(equalTo: leading, constant: gap).isActive = true
        more.centerYAnchor.constraint(equalTo: centerYAnchor).isActive = true
        more.trailingAnchor.constraint(equalTo: trailingAnchor).isActive = true
    }

    private func restyleDots() {
        let selected = selection.selectedName
        let cursor = selection.cursorName
        let cursorIsVisible = hasKeyboardFocus
        for entry in dots {
            entry.dot.setState(
                selected: entry.swatch.name == selected,
                cursor: cursorIsVisible && entry.swatch.name == cursor)
        }
        let previewName: String?
        if cursorIsVisible && selection.cursorIsHidden {
            previewName = cursor
        } else if selection.selectedIsHidden {
            previewName = selected
        } else {
            previewName = nil
        }
        more.setState(
            selected: selection.selectedIsHidden,
            cursor: cursorIsVisible && selection.cursorIsHidden,
            swatch: swatches.first { $0.name == previewName }, chrome: Theme.current.chrome)
        setAccessibilityValue(cursor == selected ? selected : "Focused \(cursor ?? "")")
        needsLayout = true
    }

    private func moveCursor(_ delta: Int) {
        guard selection.move(delta) else { return }
        restyleDots()
    }

    private func commitCursor() {
        guard let name = selection.selectCursor() else { return }
        restyleDots()
        onChange(name)
    }

    private func select(_ name: String) {
        guard selection.select(name), let selected = selection.selectedName else { return }
        restyleDots()
        onChange(selected)
    }

    private func openMore() {
        guard !isPopoverOpen else { return }
        moreRows = hiddenSwatches.map { swatch in
            let row = ListRow(
                ListRow.Content(
                    title: swatch.name, leading: .swatch(swatch.color),
                    trailing: swatch.name == selection.selectedName ? .check : nil)
            ) { [weak self] in
                self?.select(swatch.name)
                self?.closeList()
            }
            return row
        }
        moreHighlight = hiddenSwatches.firstIndex { $0.name == selection.selectedName } ?? 0
        for (index, row) in moreRows.enumerated() { row.isHighlighted = index == moreHighlight }
        popover.open(
            rows: moreRows.map { ListPopover.Row(view: $0, height: ChromeMetrics.Height.control) })
    }
}
