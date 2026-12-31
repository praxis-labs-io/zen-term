import AppKit
import ZenTermCore

final class SidebarMachineViews: NSView {
    var onSelect: (SidebarMachineScope) -> Void = { _ in }
    var onAction: (MachineAction) -> Void = { _ in }
    var onReconnect: MachineRedial.Dial?
    var onSecondaryClick: (_ machine: String?, _ tile: IconButton) -> Void = { _, _ in }
    private enum Feedback: Equatable {
        case dialing(UUID)
        case failed(UUID)
    }
    private var feedback: [String: Feedback] = [:]
    private var marks: [String: NSView] = [:]
    var onDown: () -> Void = {}
    var onFocusChanged: () -> Void = {}
    var focused: IconButton? { buttons.first { KeyboardFocus.isFocused($0, in: window) } }
    var focusStop: IconButton? { focused ?? buttons.first(where: \.isActive) }

    private var appearances: [MachineAppearance] = []
    private var heads: [SidebarSectionItem] = []
    private var buttons: [IconButton] = []
    private var covered = false
    private static let gap = ChromeMetrics.Spacing.s4
    private var tileHeight: CGFloat { showsTitles ? ChromeMetrics.Height.xl : ChromeMetrics.Height.lg }
    private var showsTitles = false
    private var columnLimit: Int { showsTitles ? 3 : 5 }

    override var intrinsicContentSize: NSSize {
        guard !buttons.isEmpty else { return NSSize(width: NSView.noIntrinsicMetric, height: 0) }
        let rows = CGFloat((buttons.count + columnLimit - 1) / columnLimit)
        return NSSize(
            width: NSView.noIntrinsicMetric,
            height: rows * tileHeight + (rows - 1) * Self.gap + SidebarView.scrollClearance)
    }

    func suppressHover(_ suppressed: Bool) {
        covered = suppressed
        for button in buttons { button.setHoverSuppressed(suppressed) }
    }

    func render(_ sections: [SidebarSectionItem], scope: SidebarMachineScope, agents: [SidebarAgentItem]) {
        let current = sections.map { MachineAppearance.load($0.machine) }
        let titles = GeneralConfig.current.machineTileTitles
        if heads != sections || appearances != current || showsTitles != titles {
            showsTitles = titles
            appearances = current
            feedback = feedback.filter { id, _ in
                sections.contains { $0.machine == id && ($0.state == .unreachable || $0.state == .connecting) }
            }
            let restore = focusedScope
            heads = sections
            rebuild()
            if let restore, let all = buttons.first {
                let target = zip(heads, buttons.dropFirst()).first {
                    restore == .machine($0.0.machine) && $0.1.isEnabled
                }
                window?.makeFirstResponder(target?.1 ?? all)
            }
        }
        guard let all = buttons.first else { return }
        all.isActive = scope == .all
        all.setAccessibilitySelected(all.isActive)
        let groups = AgentGroups.make(agents, machines: [])
        for (head, button) in zip(heads, buttons.dropFirst()) {
            button.isActive = scope == .machine(head.machine)
            button.setAccessibilitySelected(button.isActive)
            let family = groups.first { $0.machine == head.machine }?.items ?? []
            let states = family.filter { $0.offlineState == nil }.map(\.state)
            if head.isOffline || head.state == .connecting {
                button.activity = nil
            } else if states.contains(.blocked) {
                button.activity = .blocked
            } else {
                button.activity = states.contains(.done) ? .done : nil
            }
        }
    }

    private var focusedScope: SidebarMachineScope? {
        guard let focused, let index = buttons.firstIndex(of: focused) else { return nil }
        return index == 0 ? .all : .machine(heads[index - 1].machine)
    }

    private func rebuild() {
        for button in buttons { button.removeFromSuperview() }
        marks = [:]
        buttons = []
        defer { invalidateIntrinsicContentSize() }
        guard heads.count > 1 else { return }
        let columns = min(heads.count + 1, columnLimit)
        let width =
            (SidebarView.width - 2 * SidebarView.padding - CGFloat(columns - 1) * Self.gap) / CGFloat(columns)
        let size = NSSize(width: width, height: tileHeight)
        add(.all, title: "All Machines", symbol: "square.grid.2x2", size: size)
        for (head, profile) in zip(heads, appearances) {
            add(
                .machine(head.machine), title: head.displayTitle, symbol: profile.icon,
                size: size, action: head.action)
        }
        updateMarks()
        suppressHover(covered)
    }

    func canSelect(_ index: Int) -> Bool {
        guard buttons.indices.contains(index), buttons[index].isEnabled else { return false }
        return index == 0 || heads[index - 1].action == nil
    }

    func select(_ index: Int) {
        guard canSelect(index) else { return }
        buttons[index].onClick()
    }

    func cycle(_ delta: Int) {
        let selectable = buttons.indices.filter { canSelect($0) }
        guard let current = selectable.firstIndex(where: { buttons[$0].isActive }),
            let next = KeyboardFocus.step(from: current, delta: delta, count: selectable.count, wrap: true)
        else { return }
        select(selectable[next])
    }

    private func step(_ delta: Int) {
        let enabled = buttons.filter(\.isEnabled)
        guard let focused, let current = enabled.firstIndex(of: focused),
            let next = KeyboardFocus.step(from: current, delta: delta, count: enabled.count)
        else { return }
        window?.makeFirstResponder(enabled[next])
    }

    private func add(
        _ scope: SidebarMachineScope, title: String, symbol: String, size: NSSize, action: MachineAction? = nil
    ) {
        let index = buttons.count
        let shortcut: () -> String? = { [weak self] in
            guard index <= 9, self?.canSelect(index) == true else { return nil }
            return CommandCatalog.spec(for: .selectMachine(UInt8(index))).shortcut
        }
        let button = IconButton(
            symbol: symbol, size: size, accessibilityLabel: title, shortcut: shortcut,
            visibleTitle: showsTitles ? (scope == .all ? "All" : title) : nil, restsFilled: true,
            restInk: action == nil ? .subtle : .faint
        ) { [weak self] in
            if case .reconnect(let name) = action, case .machine(let id?) = scope, let dial = self?.onReconnect {
                self?.start(id: id, name: name, dial: dial)
            } else if let action {
                self?.onAction(action)
            } else {
                self?.onSelect(scope)
            }
        }
        if let action {
            button.actionImage = IconCatalog.image(
                SidebarMachineSection.look(of: action).symbol, pointSize: ChromeMetrics.Icon.sm)
        }
        if case .machine(let id) = scope {
            button.onSecondaryClick = { [weak self, weak button] _ in button.map { self?.onSecondaryClick(id, $0) } }
        }
        button.isKeyboardFocusable = true
        button.focusesOnClick = false
        button.firesOnRelease = true
        button.onFocusChange = { [weak self] _ in self?.onFocusChanged() }
        button.onArrowLeft = { [weak self] in self?.step(-1) }
        button.onArrowRight = { [weak self] in self?.step(1) }
        button.onArrowDown = { [weak self] in self?.onDown() }
        let column = CGFloat(buttons.count % columnLimit)
        let row = CGFloat(buttons.count / columnLimit)
        addSubview(button)
        buttons.append(button)
        NSLayoutConstraint.activate([
            button.leadingAnchor.constraint(equalTo: leadingAnchor, constant: column * (size.width + Self.gap)),
            button.topAnchor.constraint(equalTo: topAnchor, constant: row * (size.height + Self.gap)),
        ])
    }

    private func start(id: String, name: String, dial: MachineRedial.Dial) {
        let token = UUID()
        feedback[id] = .dialing(token)
        updateMarks()
        dial(name) { [weak self] failure in
            guard let self, feedback[id] == .dialing(token) else { return }
            feedback[id] = failure == nil ? nil : .failed(token)
            updateMarks()
            guard failure != nil else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + Motion.Linger.notice) { [weak self] in
                guard let self, feedback[id] == .failed(token) else { return }
                feedback[id] = nil
                updateMarks()
            }
        }
    }

    private func updateMarks() {
        for (head, button) in zip(heads, buttons.dropFirst()) {
            guard let id = head.machine else { continue }
            marks.removeValue(forKey: id)?.removeFromSuperview()
            button.replaceGlyph(with: nil)
            let mark: NSView
            button.isEnabled = true
            let name = head.displayTitle
            if let action = head.action {
                button.setLabel("\(SidebarMachineSection.look(of: action).tooltip) \(name)")
            } else {
                button.setLabel(name)
            }
            if case .failed = feedback[id] {
                mark = glyph("exclamationmark.circle", color: Theme.current.chrome.destructive.nsColor)
                button.setLabel("Could not reconnect to \(name)")
                button.isEnabled = false
            } else if feedback[id] != nil || head.state == .connecting {
                let spinner = Spinner()
                spinner.isSpinning = true
                mark = spinner
                button.isEnabled = false
                button.setLabel("Connecting to \(name)")
            } else {
                continue
            }
            marks[id] = mark
            button.replaceGlyph(with: mark)
        }
    }

    private func glyph(_ symbol: String, color: NSColor) -> NSView {
        let mark = GlyphView()
        mark.image = IconCatalog.image(symbol, pointSize: ChromeMetrics.Icon.sm, weight: .medium)
        mark.contentTintColor = color
        mark.translatesAutoresizingMaskIntoConstraints = false
        return mark
    }
}
