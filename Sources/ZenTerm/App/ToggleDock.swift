import AppKit
import TabKit

final class ToggleDock: NSView, ThemeReapplying {
    private let bottomBtn: IconButton
    private let rightBtn: IconButton
    private let scratchBtn: IconButton
    private var fixedButtons: [ToolbarButton: IconButton] = [:]
    private var hiddenButtons: Set<ToolbarButton>
    /// Held across renders, since `surface(_:busy:onScreen:)` only re-decides an off-screen button.
    private var surfacedButtons: Set<ToolbarButton> = []
    private var surfacedTab: TabID?
    private var toolFloatBtns: [String: IconButton] = [:]
    /// Built and hidden, not skipped: the dot is a hidden live float's only handle.
    private var toolbarHiddenFloatIDs: Set<String> = []
    private var dividers: [NSView] = []
    private var dividerLines: [NSView] = []
    private let stack = NSStackView()
    private let onToolFloat: (ToolFloat) -> Void

    init(
        onNewTab: @escaping () -> Void,
        onBottom: @escaping () -> Void,
        onRight: @escaping () -> Void,
        toolFloats: [ToolFloat], onToolFloat: @escaping (ToolFloat) -> Void,
        hiddenButtons: Set<ToolbarButton> = []
    ) {
        self.onToolFloat = onToolFloat
        self.hiddenButtons = hiddenButtons
        func button(
            _ symbol: String, _ label: String, _ action: KeyInterceptor.ReservedChord,
            _ onClick: @escaping () -> Void
        ) -> IconButton {
            IconButton(
                symbol: symbol, pointSize: ChromeMetrics.Icon.sm, accessibilityLabel: label,
                shortcut: { CommandCatalog.spec(for: action).shortcut }, onClick: onClick)
        }
        let newTab = button("plus", "New tab", .newTab, onNewTab)
        bottomBtn = button(DrawerEdge.bottom.symbol, "Toggle bottom drawer", DrawerEdge.bottom.toggleChord, onBottom)
        rightBtn = button(DrawerEdge.right.symbol, "Toggle right drawer", DrawerEdge.right.toggleChord, onRight)
        let scratch = ToolFloat.scratch
        scratchBtn = button(
            scratch.icon, scratch.title, .toggleToolFloat(scratch.id), { onToolFloat(scratch) })
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        fixedButtons = [
            .newTab: newTab, .bottomDrawer: bottomBtn, .rightDrawer: rightBtn, .scratch: scratchBtn,
        ]
        dividerLines = ToolbarButton.groups.map { _ in Self.dividerLine() }
        dividers = dividerLines.map(Self.padded)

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

    var rightActivityDotForTesting: StateDot { rightBtn.activityDotForTesting }
    var scratchActivityDotForTesting: StateDot { scratchBtn.activityDotForTesting }
    var scratchActiveForTesting: Bool { scratchBtn.isActive }
    var rightActiveForTesting: Bool { rightBtn.isActive }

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
                shortcut: { CommandCatalog.spec(for: .toggleToolFloat(spec.id)).shortcut },
                onClick: { [weak self] in self?.onToolFloat(spec) }
            )
            btn.isHidden = !spec.showsInToolbar
            toolFloatBtns[spec.id] = btn
            stack.addArrangedSubview(btn)
        }
        refreshVisibility()
    }

    func setHiddenButtons(_ hidden: Set<ToolbarButton>) {
        hiddenButtons = hidden
        refreshVisibility()
    }

    private func refreshVisibility() {
        for (button, view) in fixedButtons {
            view.isHidden = !isVisible(button)
        }
        let groupVisible =
            ToolbarButton.groups.map { group in
                group.contains { isVisible($0) }
            } + [toolFloatBtns.values.contains { !$0.isHidden }]
        for (index, divider) in dividers.enumerated() {
            divider.isHidden = !(groupVisible[...index].contains(true) && groupVisible[index + 1])
        }
    }

    private func isVisible(_ button: ToolbarButton) -> Bool {
        !hiddenButtons.contains(button) || surfacedButtons.contains(button)
    }

    func render(
        overlay: OverlayState, floatID: String?, tab: TabID? = nil,
        isLiveInBackground: (String) -> Bool = { _ in false },
        isFloatBusy: (String) -> Bool = { _ in false },
        drawerAttention: (DrawerEdge) -> SurfaceAttention = { _ in .idle },
        floatAttention: (String) -> SurfaceAttention = { _ in .idle },
        showsToolFloat: (String) -> Bool = { _ in true }
    ) {
        if tab != surfacedTab {
            surfacedTab = tab
            surfacedButtons = []
        }

        for (id, btn) in toolFloatBtns {
            let isLive = isLiveInBackground(id)
            btn.isActive = floatID == id
            btn.activity = isLive ? .live : nil
            btn.isHidden = !showsToolFloat(id) || (toolbarHiddenFloatIDs.contains(id) && floatID != id && !isLive)
        }

        scratchBtn.isActive = floatID == ToolFloat.scratch.id
        let scratchAttention = floatAttention(ToolFloat.scratch.id)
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

        surface(
            .bottomDrawer, busy: overlay.bottomBusy || drawerAttention(.bottom) != .idle,
            onScreen: bottomBtn.isActive)
        surface(
            .rightDrawer, busy: overlay.rightBusy || drawerAttention(.right) != .idle,
            onScreen: rightBtn.isActive)
        surface(
            .scratch, busy: isFloatBusy(ToolFloat.scratch.id) || scratchAttention != .idle,
            onScreen: scratchBtn.isActive)
        refreshVisibility()
    }

    /// Holds while on screen, so the button doesn't vanish under the pointer or flash on open.
    private func surface(_ button: ToolbarButton, busy: Bool, onScreen: Bool) {
        guard hiddenButtons.contains(button) else {
            surfacedButtons.remove(button)
            return
        }
        guard !onScreen else { return }
        if busy {
            surfacedButtons.insert(button)
        } else {
            surfacedButtons.remove(button)
        }
    }

    func reapplyTheme() {
        let dividerColor = Theme.current.chrome.fill(alpha: ChromeTheme.divider).cgColor
        for line in dividerLines { line.layer?.backgroundColor = dividerColor }
    }

    private static func dividerLine() -> NSView {
        let v = NSView()
        v.wantsLayer = true
        v.layer?.backgroundColor = Theme.current.chrome.fill(alpha: ChromeTheme.divider).cgColor
        v.translatesAutoresizingMaskIntoConstraints = false
        v.widthAnchor.constraint(equalToConstant: ChromeMetrics.Border.width).isActive = true
        v.heightAnchor.constraint(equalToConstant: ChromeMetrics.Spacing.s12).isActive = true
        return v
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
