import AppKit
import TerminalKit

final class SettingsAppearanceSection: SettingsFormSection {
    override var landing: SettingsLanding { .appearance }
    override var rows: [SettingsRowDescription] { Self.rowDescriptions }
    static let rowDescriptions: [SettingsRowDescription] = [
        .init(name: "Theme", group: "Theme", settingKey: "theme", focusKey: "theme"),
        .init(name: "Accent color", group: "Theme", settingKey: "accent-color", focusKey: "accent-color"),
        .init(name: "Icon style", group: "Theme", settingKey: "icon-style", focusKey: "icon-style"),
        .init(
            name: "Tab bar position", description: "Moves the toolbar with it", group: "Window",
            settingKey: "tab-bar-position", focusKey: "tab-bar-position"),
        .init(
            name: "Window buttons", description: "Always shown with the tab bar at the top", group: "Window",
            settingKey: "window-chrome", focusKey: "window-chrome"),
        .init(name: "Machine tiles", group: "Window", settingKey: "machine-tiles", focusKey: "machine-tiles"),
        .init(
            name: "Machine tile titles", group: "Window", settingKey: "machine-tile-titles",
            focusKey: "machine-tile-titles"),
        .init(name: "Pane headers", group: "Window", settingKey: "pane-headers", focusKey: "pane-headers"),
        .init(
            name: "Toolbar buttons", description: "Shortcuts work when hidden", group: "Window",
            settingKey: "hide-toolbar-buttons", focusKey: "hide-toolbar-buttons"),
        .init(
            name: "Backdrop alpha", description: "Tint strength over the window blur", group: "Layout",
            settingKey: "backdrop-alpha", focusKey: "backdrop-alpha"),
        .init(name: "Pane gap", group: "Layout", settingKey: "pane-gap", focusKey: "pane-gap"),
        .init(
            name: "Default bottom drawer height", description: "Applies to new tabs", group: "Layout",
            settingKey: "bottom-drawer-fraction", focusKey: "bottom-drawer-fraction"),
        .init(
            name: "Default right drawer width", description: "Applies to new tabs", group: "Layout",
            settingKey: "right-drawer-fraction", focusKey: "right-drawer-fraction"),
        .init(
            name: "Drawer resize step", description: "Amount per resize shortcut", group: "Layout",
            settingKey: "drawer-resize-step", focusKey: "drawer-resize-step"),
        .init(
            name: "Max drawer width/height", group: "Layout", settingKey: "max-drawer-fraction",
            focusKey: "max-drawer-fraction"),
        .init(name: "Reduce motion", group: "Motion", settingKey: "reduce-motion", focusKey: "reduce-motion"),
    ]

    private var themeEntries: [ThemeEntry] = []
    private weak var themeDropdown: Dropdown?
    private weak var accentPicker: ColorSwatchPicker?
    private weak var iconStyleSegmented: SegmentedControl?
    private weak var tabBarPositionSegmented: SegmentedControl?

    static let iconStyleOptions = GeneralConfig.IconStyle.allCases.map(\.displayName)

    override func populate() {
        addGroup("Theme") {
            self.addThemeRow()
            self.addAccentRow()
            self.addIconStyleRow()
        }
        addGroup("Window") {
            self.addTabBarPositionRow()
            self.addToggleRow(
                key: "window-chrome", caption: "Window buttons", blurb: "Always shown with the tab bar at the top",
                read: { $0.showsWindowButtons }, enabled: { $0.tabBarPosition == .bottom })
            self.addToggleRow(
                key: "machine-tiles", caption: "Machine tiles", blurb: "Filter the sidebar by machine",
                read: { $0.machineTiles })
            self.addToggleRow(
                key: "machine-tile-titles", caption: "Machine tile titles", blurb: nil,
                read: { $0.machineTileTitles }, enabled: { $0.machineTiles })
            self.addToggleRow(key: "pane-headers", caption: "Pane headers", blurb: nil, read: { $0.paneHeaders })
            self.addToolbarButtonsRow()
        }
        addGroup("Layout") {
            self.addStepperRow(
                key: "backdrop-alpha", caption: "Backdrop alpha", blurb: "Tint strength over the window blur",
                range: 82...100, step: 1, unit: "%",
                read: { SettingsNumberConversion.percent(Double($0.backdropAlpha)) },
                writeValue: { LayoutFormat.number(CGFloat(SettingsNumberConversion.fraction($0))) })
            self.addStepperRow(
                key: "pane-gap", caption: "Pane gap", blurb: nil,
                range: 8...24, step: 1, unit: "px", read: { Double($0.panelGap) })
            self.addStepperRow(
                key: "bottom-drawer-fraction", caption: "Default bottom drawer height",
                blurb: "Applies to new tabs", range: 10...90, step: 1, unit: "%",
                read: { SettingsNumberConversion.percent(Double($0.bottomDrawerFraction)) },
                writeValue: { LayoutFormat.number(CGFloat(SettingsNumberConversion.fraction($0))) })
            self.addStepperRow(
                key: "right-drawer-fraction", caption: "Default right drawer width",
                blurb: "Applies to new tabs", range: 10...90, step: 1, unit: "%",
                read: { SettingsNumberConversion.percent(Double($0.rightDrawerFraction)) },
                writeValue: { LayoutFormat.number(CGFloat(SettingsNumberConversion.fraction($0))) })
            self.addStepperRow(
                key: "drawer-resize-step", caption: "Drawer resize step",
                blurb: "Amount per resize shortcut", range: 4...400, step: 1, unit: "px",
                read: { Double($0.drawerResizeStep) })
            self.addStepperRow(
                key: "max-drawer-fraction", caption: "Max drawer width/height",
                blurb: nil, range: 30...95, step: 1, unit: "%",
                read: { SettingsNumberConversion.percent(Double($0.maxDrawerFraction)) },
                writeValue: { LayoutFormat.number(CGFloat(SettingsNumberConversion.fraction($0))) })
        }
        addGroup("Motion") {
            self.addToggleRow(
                key: "reduce-motion", caption: "Reduce motion", blurb: nil, read: { Self.reducesMotion($0) },
                token: { LayoutFormat.reduceMotionToken($0 ? .on : .off) })
        }
    }

    private func addTabBarPositionRow() {
        registerScalarKey("tab-bar-position")
        let positions = GeneralConfig.TabBarPosition.allCases
        let segmented = SegmentedControl(
            options: positions.map(\.displayName), selectedIndex: Self.currentTabBarPositionIndex()
        ) { [weak self] index in
            self?.write("tab-bar-position", positions[index].rawValue, row: "tab-bar-position")
        }
        tabBarPositionSegmented = segmented
        addCustomRow(
            key: "tab-bar-position", caption: "Tab bar position", description: "Moves the toolbar with it",
            control: segmented, focusStop: segmented, width: nil,
            refresh: { [weak self] in
                self?.tabBarPositionSegmented?.setSelection(Self.currentTabBarPositionIndex())
            })
    }

    private static func currentTabBarPositionIndex() -> Int {
        GeneralConfig.TabBarPosition.allCases.firstIndex(of: GeneralConfig.current.tabBarPosition) ?? 0
    }

    private weak var toolbarList: CheckboxDropdown?

    private func addToolbarButtonsRow() {
        registerScalarKey("hide-toolbar-buttons")
        let list = CheckboxDropdown(
            title: Self.toolbarSummary(), items: Self.toolbarItems()
        ) { [weak self] index in
            guard let self else { return }
            var hidden = GeneralConfig.current.hiddenToolbarButtons
            let button = ToolbarButton.allCases[index]
            if hidden.contains(button) {
                hidden.remove(button)
            } else {
                hidden.insert(button)
            }
            self.writeOrRemove(
                "hide-toolbar-buttons",
                hidden.isEmpty ? nil : LayoutFormat.hideToolbarButtonsToken(hidden),
                row: "hide-toolbar-buttons")
        }
        toolbarList = list
        addCustomRow(
            key: "hide-toolbar-buttons", caption: "Toolbar buttons",
            description: "Shortcuts work when hidden",
            control: list, focusStop: list, width: ChromeMetrics.ControlWidth.list,
            refresh: { [weak self] in
                self?.toolbarList?.setItems(Self.toolbarItems(), title: Self.toolbarSummary())
            })
    }

    private static func toolbarItems() -> [CheckboxDropdownItem] {
        let hidden = GeneralConfig.current.hiddenToolbarButtons
        return ToolbarButton.allCases.map {
            CheckboxDropdownItem(title: $0.displayName, isChecked: !hidden.contains($0))
        }
    }

    private static func toolbarSummary() -> String {
        let hidden = GeneralConfig.current.hiddenToolbarButtons.count
        return hidden == 0 ? "All shown" : "\(hidden) hidden"
    }

    private func addThemeRow() {
        registerScalarKey("theme")
        themeEntries = ThemeCatalog.entries()
        let selected = currentThemeIndex()
        let dropdown = Dropdown(items: Self.themeItems(themeEntries, selected: selected), selectedIndex: selected) {
            [weak self] index in self?.selectTheme(index)
        }
        themeDropdown = dropdown

        addCustomRow(
            key: "theme", caption: "Theme", description: nil,
            control: dropdown, focusStop: dropdown, width: ChromeMetrics.ControlWidth.list,
            refresh: { [weak self] in self?.refreshThemeRow() })

        let entries = themeEntries
        Task { [weak self, weak dropdown] in
            let labeled = await ThemeCatalog.readingLightness(of: entries)
            guard let self, let dropdown, self.themeDropdown === dropdown else { return }
            self.themeEntries = labeled
            Self.relabel(dropdown, with: labeled)
        }
    }

    // An open list keeps its rows until it next opens: rebuilding them would move the row under the pointer.
    static func relabel(_ dropdown: Dropdown, with entries: [ThemeEntry]) {
        let selected = dropdown.selectedIndex
        dropdown.setItems(themeItems(entries, selected: selected), selectedIndex: selected)
    }

    static func themeItems(_ entries: [ThemeEntry], selected: Int) -> [DropdownItem] {
        entries.enumerated().map { index, entry in
            DropdownItem(
                title: entry.displayName,
                group: themeGroup(entry),
                note: entry.isDark.map { $0 ? "Dark" : "Light" },
                isSelected: index == selected)
        }
    }

    private static func themeGroup(_ entry: ThemeEntry) -> String {
        if ThemeCatalog.ownThemeNames.contains(entry.name) { return "ZenTerm" }
        return entry.source == .user ? "Your themes" : "Bundled"
    }

    private func currentThemeIndex() -> Int {
        let name = GeneralConfig.current.themeName ?? ThemeCatalog.defaultThemeName
        return themeEntries.firstIndex { $0.name == name } ?? 0
    }

    private func selectTheme(_ index: Int) {
        guard themeEntries.indices.contains(index) else { return }
        write("theme", themeEntries[index].name, row: "theme")
    }

    private func refreshThemeRow() {
        let selected = currentThemeIndex()
        themeDropdown?.setItems(Self.themeItems(themeEntries, selected: selected), selectedIndex: selected)
    }

    private func addAccentRow() {
        registerScalarKey("accent-color")
        let picker = ColorSwatchPicker(
            swatches: accentSwatches(), selectedName: currentAccentName(), hiddenNames: hiddenAccentNames()
        ) {
            [weak self] name in self?.selectAccent(name)
        }
        accentPicker = picker

        addCustomRow(
            key: "accent-color", caption: "Accent color", description: currentAccentName(),
            control: picker, focusStop: picker, width: nil,
            refresh: { [weak self] in self?.refreshAccentRow() })
    }

    private func accentSwatches() -> [ColorSwatch] {
        let theme = Theme.current
        return AccentSlot.allCases.map { slot in
            ColorSwatch(name: slot.displayName, color: slot.color(in: theme.terminal).nsColor)
        }
    }

    private func hiddenAccentNames() -> Set<String> {
        Set(AccentSlot.allCases.filter { $0 == .black || $0 == .white || $0.isBright }.map(\.displayName))
    }

    private func currentAccentName() -> String {
        (GeneralConfig.current.accentColor ?? Theme.current.themeAccent).displayName
    }

    private func selectAccent(_ name: String) {
        guard let slot = AccentSlot.allCases.first(where: { $0.displayName == name }) else { return }
        let value = slot == Theme.current.themeAccent ? nil : slot.rawValue
        writeOrRemove("accent-color", value, row: "accent-color")
    }

    private func refreshAccentRow() {
        let name = currentAccentName()
        accentPicker?.setSwatches(accentSwatches())
        accentPicker?.setSelection(name)
        rowFor("accent-color")?.setDescription(name)
    }

    private func addIconStyleRow() {
        registerScalarKey("icon-style")
        let selected = Self.currentIconStyleIndex()
        let segmented = SegmentedControl(
            options: Self.iconStyleOptions, selectedIndex: selected,
            preview: { index in
                IconBadge(process: .workspace, size: .small, style: GeneralConfig.IconStyle.allCases[index])
            },
            onChange: { [weak self] index in self?.selectIconStyle(index) })
        iconStyleSegmented = segmented

        addCustomRow(
            key: "icon-style", caption: "Icon style", description: nil,
            control: segmented, focusStop: segmented, width: nil,
            refresh: { [weak self] in self?.refreshIconStyleRow() })
    }

    private static func currentIconStyleIndex() -> Int {
        GeneralConfig.IconStyle.allCases.firstIndex(of: GeneralConfig.current.iconStyle) ?? 0
    }

    private func selectIconStyle(_ index: Int) {
        let styles = GeneralConfig.IconStyle.allCases
        guard styles.indices.contains(index) else { return }
        write("icon-style", styles[index].rawValue, row: "icon-style")
    }

    private func refreshIconStyleRow() {
        let selected = Self.currentIconStyleIndex()
        iconStyleSegmented?.setSelection(selected)
    }

    override func reapplyTheme() {
        super.reapplyTheme()
        refreshAccentRow()
        refreshIconStyleRow()
    }

    /// Static so the stored read closure doesn't retain the section.
    private static func reducesMotion(_ config: GeneralConfig) -> Bool {
        switch config.reduceMotion {
        case .on: return true
        case .off: return false
        case .system: return Motion.isReduceMotionEnabled()
        }
    }
}
