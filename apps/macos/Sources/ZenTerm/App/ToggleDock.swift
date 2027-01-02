import AppKit
import TabKit
import ZenTermCore

final class ToggleDock: NSView {
    private let bottomBtn: IconButton
    private let rightBtn: IconButton
    private let scratchBtn: IconButton
    private var fixedButtons: [ToolbarButton: IconButton] = [:]
    private var visibility: ToolbarButtonVisibility
    private var toolFloatBtns: [String: IconButton] = [:]
    /// Built and hidden, not skipped: the dot is a hidden live float's only handle.
    private var toolbarHiddenFloatIDs: Set<String> = []
    private var dividers: [NSView] = []
    private let stack = NSStackView()
    private let onToolFloat: (ToolFloat) -> Void
    private let floatMenu = RowMenu()
    var toolFloatMenu: ((ToolFloat) -> [[RowMenu.Item]])?

    init(
        onNewTab: @escaping () -> Void,
        onBottom: @escaping () -> Void,
        onRight: @escaping () -> Void,
        toolFloats: [ToolFloat], onToolFloat: @escaping (ToolFloat) -> Void,
        hiddenButtons: Set<ToolbarButton> = []
    ) {
        self.onToolFloat = onToolFloat
        visibility = ToolbarButtonVisibility(hidden: hiddenButtons)
        func button(
            _ symbol: String, _ label: String, _ action: KeyAction,
            _ onClick: @escaping () -> Void
        ) -> IconButton {
            IconButton(
                symbol: symbol, pointSize: ChromeMetrics.Icon.sm, accessibilityLabel: label,
                shortcut: { CommandCatalog.spec(for: action).shortcut }, onClick: onClick)
        }
        let newTab = button("plus", "New tab", .command(.newTab), onNewTab)
        bottomBtn = button(DrawerEdge.bottom.symbol, "Toggle bottom drawer", DrawerEdge.bottom.toggleChord, onBottom)
        rightBtn = button(DrawerEdge.right.symbol, "Toggle right drawer", DrawerEdge.right.toggleChord, onRight)
        let scratch = ToolFloat.scratch
        scratchBtn = button(
            scratch.icon, scratch.title, .toggleFloat(scratch.id), { onToolFloat(scratch) })
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        fixedButtons = [
            .newTab: newTab, .bottomDrawer: bottomBtn, .rightDrawer: rightBtn, .scratch: scratchBtn,
        ]
        dividers = ToolbarButton.groups.map { _ in Self.padded(Self.dividerLine()) }

        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = ChromeMetrics.Spacing.s4
        stack.translatesAutoresizingMaskIntoConstraints = false
        for (index, group) in ToolbarButton.groups.enumerated() {
            for view in group.compactMap({ fixedButtons[$0] }) {
                stack.addArrangedSubview(view)
            }
            stack.addArrangedSubview(dividers[index])
        }
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        setToolFloats(toolFloats)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    var toolFloatButtonIDsForTesting: [String] {
        stack.arrangedSubviews.compactMap { view in
            guard !view.isHidden else { return nil }
            return toolFloatBtns.first { $0.value === view }?.key
        }
    }

    var bottomActivityForTesting: Bool { bottomBtn.activity != nil }
    var rightActivityForTesting: Bool { rightBtn.activity != nil }

    var scratchActivityForTesting: Bool { scratchBtn.activity != nil }

    var scratchActiveForTesting: Bool { scratchBtn.isActive }

    var dottedToolFloatIDsForTesting: Set<String> {
        Set(toolFloatBtns.filter { $0.value.activity != nil }.keys)
    }

    var hasNewTabButtonForTesting: Bool {
        stack.arrangedSubviews.contains {
            ($0 as? IconButton)?.accessibilityLabel() == "New tab" && !$0.isHidden
        }
    }

    var visibleLayoutForTesting: [String] {
        stack.arrangedSubviews.filter { !$0.isHidden }.map { view in
            (view as? IconButton)?.accessibilityLabel() ?? "│"
        }
    }

    func floatButton(_ id: String) -> NSView? {
        id == ToolFloat.scratch.id ? scratchBtn : toolFloatBtns[id]
    }

    func setToolFloats(_ toolFloats: [ToolFloat]) {
        for button in toolFloatBtns.values {
            stack.removeArrangedSubview(button)
            button.removeFromSuperview()
        }
        toolFloatBtns = [:]
        toolbarHiddenFloatIDs = Set(toolFloats.filter { !$0.showsInToolbar }.map(\.id))
        for spec in toolFloats {
            let btn = IconButton(
                symbol: spec.icon, pointSize: ChromeMetrics.Icon.sm, accessibilityLabel: spec.title,
                shortcut: { CommandCatalog.spec(for: .toggleFloat(spec.id)).shortcut },
                onClick: { [weak self] in self?.onToolFloat(spec) }
            )
            btn.onSecondaryClick = { [weak self, weak btn] point in
                guard let self, let btn, let groups = toolFloatMenu?(spec) else { return }
                floatMenu.open(groups, from: btn, placement: .atPointer(point))
            }
            btn.isHidden = !spec.showsInToolbar
            toolFloatBtns[spec.id] = btn
            stack.addArrangedSubview(btn)
        }
        refreshVisibility()
    }

    func setHiddenButtons(_ hidden: Set<ToolbarButton>) {
        visibility.hidden = hidden
        refreshVisibility()
    }

    private func refreshVisibility() {
        for (button, view) in fixedButtons {
            view.isHidden = !visibility.isVisible(button)
        }
        let groupVisible =
            ToolbarButton.groups.map { group in
                group.contains { visibility.isVisible($0) }
            } + [toolFloatBtns.values.contains { !$0.isHidden }]
        for (index, divider) in dividers.enumerated() {
            divider.isHidden = !(groupVisible[...index].contains(true) && groupVisible[index + 1])
        }
    }

    func render(
        overlay: OverlayState, floatID: String?, tab: TabID? = nil,
        isLiveInBackground: (String) -> Bool = { _ in false },
        isFloatBusy: (String) -> Bool = { _ in false },
        drawerAttention: (DrawerEdge) -> SurfaceAttention = { _ in .idle },
        floatAttention: (String) -> SurfaceAttention = { _ in .idle },
        floatHoldsPage: (String) -> Bool = { _ in false }
    ) {
        for (id, btn) in toolFloatBtns {
            let isLive = isLiveInBackground(id)
            btn.isActive = floatID == id
            btn.activity = isLive ? .live : nil
            btn.isHidden = toolbarHiddenFloatIDs.contains(id) && floatID != id && !isLive
            if btn.isHidden, floatMenu.anchor === btn { floatMenu.close() }
        }

        scratchBtn.isActive = floatID == ToolFloat.scratch.id
        scratchBtn.activity = isLiveInBackground(ToolFloat.scratch.id) ? .live : nil

        let floatCoversTab = floatID != nil
        if floatCoversTab {
            bottomBtn.isActive = false
            rightBtn.isActive = false
        } else {
            switch overlay.zoomed {
            case nil:
                bottomBtn.isActive = overlay.isBottomOpen
                rightBtn.isActive = overlay.isRightOpen
            case .pane:
                bottomBtn.isActive = false
                rightBtn.isActive = false
            case .bottomDrawer:
                bottomBtn.isActive = true
                rightBtn.isActive = false
            case .rightDrawer:
                bottomBtn.isActive = false
                rightBtn.isActive = true
            }
        }

        bottomBtn.activity = overlay.bottomBusy && !bottomBtn.isActive ? .live : nil
        rightBtn.activity = overlay.rightBusy && !rightBtn.isActive ? .live : nil

        var wantingAttention: Set<ToolbarButton> = []
        if drawerAttention(.bottom) != .idle { wantingAttention.insert(.bottomDrawer) }
        if drawerAttention(.right) != .idle { wantingAttention.insert(.rightDrawer) }
        if floatAttention(ToolFloat.scratch.id) != .idle { wantingAttention.insert(.scratch) }
        visibility.update(
            tab: tab, overlay: overlay, scratchIsBusy: isFloatBusy(ToolFloat.scratch.id),
            scratchHoldsPage: floatHoldsPage(ToolFloat.scratch.id), wantingAttention: wantingAttention,
            onScreen: Set(fixedButtons.filter { $0.value.isActive }.keys))
        refreshVisibility()
    }

    private static func dividerLine() -> NSView {
        let line = Divider(.vertical, strength: .divider)
        line.heightAnchor.constraint(equalToConstant: ChromeMetrics.Spacing.s12).isActive = true
        return line
    }

    // Padding lives inside the divider because a hidden neighbor drops the stack's custom spacing.
    private static func padded(_ line: NSView) -> NSView {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(line)
        NSLayoutConstraint.activate([
            line.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: ChromeMetrics.Spacing.s4),
            line.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -ChromeMetrics.Spacing.s4),
            line.topAnchor.constraint(equalTo: container.topAnchor),
            line.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        return container
    }
}
