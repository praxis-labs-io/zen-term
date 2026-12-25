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
        private var swatch: ColorSwatch?
        private var selected = false
        private var cursor = false
        private let moreGlyph: NSImageView?

        init(swatch: ColorSwatch? = nil) {
            self.swatch = swatch
            moreGlyph = swatch == nil ? NSImageView() : nil
            let name = swatch?.name ?? "More colors"
            super.init(tooltip: TooltipHost(label: name))
            translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                widthAnchor.constraint(equalToConstant: ChromeMetrics.Height.sm),
                heightAnchor.constraint(equalToConstant: ChromeMetrics.Height.sm),
            ])
            if let glyph = moreGlyph {
                glyph.image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: nil)
                glyph.symbolConfiguration = .init(pointSize: ChromeMetrics.Icon.sm, weight: .medium)
                glyph.translatesAutoresizingMaskIntoConstraints = false
                addSubview(glyph)
                NSLayoutConstraint.activate([
                    glyph.centerXAnchor.constraint(equalTo: centerXAnchor),
                    glyph.centerYAnchor.constraint(equalTo: centerYAnchor),
                ])
            }
            setAccessibilityElement(true)
            setAccessibilityRole(swatch == nil ? .button : .radioButton)
            setAccessibilityLabel(name)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        func setState(selected: Bool, cursor: Bool, swatch: ColorSwatch?) {
            self.swatch = swatch
            self.selected = selected
            self.cursor = cursor
            if let glyph = moreGlyph {
                glyph.isHidden = swatch != nil
                glyph.contentTintColor = Theme.current.chrome.ink(.subtle)
                setAccessibilityLabel(swatch.map { "More colors, \($0.name)" } ?? "More colors")
            } else {
                setAccessibilitySelected(selected)
            }
            needsDisplay = true
        }

        override func draw(_ dirtyRect: NSRect) {
            guard let swatch else { return }
            let chrome = Theme.current.chrome
            let inset = (bounds.width - ChromeMetrics.Icon.sm) / 2
            let circle = bounds.insetBy(dx: inset, dy: inset)
            swatch.color.setFill()
            NSBezierPath(ovalIn: circle).fill()
            func ring(_ color: NSColor, outset: CGFloat) {
                color.setStroke()
                let path = NSBezierPath(ovalIn: circle.insetBy(dx: -outset, dy: -outset))
                path.lineWidth = ChromeMetrics.Border.width
                path.stroke()
            }
            ring(chrome.fill(alpha: ChromeTheme.swatchRing), outset: -ChromeMetrics.Border.width / 2)
            if selected { ring(chrome.foreground.nsColor, outset: ChromeMetrics.Spacing.s2) }
            if cursor { ring(chrome.focusRing, outset: ChromeMetrics.Spacing.s4) }
        }
    }

    private var swatches: [ColorSwatch]
    private let hiddenNames: Set<String>
    private let onChange: (String) -> Void
    private var selection: ColorSwatchSelection
    private var dots: [(swatch: ColorSwatch, dot: Dot)] = []
    private var moreRows: [ListRow] = []
    private var moreHighlight = 0
    private let more = Dot()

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
        restyleDots()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var intrinsicContentSize: NSSize {
        let count = dots.count + (hiddenSwatches.isEmpty ? 0 : 1)
        return NSSize(width: CGFloat(count) * ChromeMetrics.Height.sm, height: ChromeMetrics.Height.sm)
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
        restyleDots()
    }

    func setSwatches(_ updated: [ColorSwatch]) {
        guard updated.map(\.name) == selection.names else { return }
        swatches = updated
        for (index, swatch) in visibleSwatches.enumerated() {
            dots[index].swatch = swatch
        }
        for (row, swatch) in zip(moreRows, hiddenSwatches) {
            row.render(moreContent(for: swatch))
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
            NSLayoutConstraint.activate([
                dot.leadingAnchor.constraint(equalTo: leading),
                dot.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
            previous = dot
        }
        guard !hiddenSwatches.isEmpty else {
            previous.trailingAnchor.constraint(equalTo: trailingAnchor).isActive = true
            return
        }
        let leading = previous === self ? leadingAnchor : previous.trailingAnchor
        more.leadingAnchor.constraint(equalTo: leading).isActive = true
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
                cursor: cursorIsVisible && entry.swatch.name == cursor, swatch: entry.swatch)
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
            swatch: swatches.first { $0.name == previewName })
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

    private func moreContent(for swatch: ColorSwatch) -> ListRow.Content {
        ListRow.Content(
            title: swatch.name, leading: .swatch(swatch.color),
            trailing: swatch.name == selection.selectedName ? .check : nil)
    }

    private func openMore() {
        guard !isPopoverOpen else { return }
        moreRows = hiddenSwatches.map { swatch in
            let row = ListRow(moreContent(for: swatch)) { [weak self] in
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
